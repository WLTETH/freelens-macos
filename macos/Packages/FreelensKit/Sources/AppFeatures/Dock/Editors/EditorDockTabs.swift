/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import KubeKit
import SidecarClient
import SwiftUI

/// The editor tabs of the dock: create and edit a resource, install and upgrade a chart.
@MainActor
enum EditorTabs {
  static let createKind = "create-resource"
  static let editKind = "edit-resource"
  static let installKind = "install-chart"
  static let upgradeKind = "upgrade-chart"

  private static let editKey = "edit_resource_store"
  private static let createKey = "create_resource"
  private static let installKey = "install_charts"
  private static let upgradeKey = "chart_releases"

  static func kinds(sessions: EditorSessions = .shared, slots: HelmEditorSlots = .shared) -> [DockTabKind] {
    [
      DockTabKind(
        kind: createKind, systemImage: "pencil",
        newTab: DockNewTabItem(title: "Create resource", systemImage: "pencil", orderNumber: 20) { context in
          context.dock.createTab(kind: createKind, title: "Create resource")
        },
        content: { tab, context in CreateResourceView(tab: tab, context: context, sessions: sessions) },
        onClose: { tab, context in
          sessions.creates[tab.id] = nil
          drop(tab.id, key: createKey, context: context, sessions: sessions)
        },
        install: { docks in
          sessions.attach(docks)
          docks.resources?.actions.edit = { [weak docks] object in
            guard let docks else { return }
            Task { await edit(object, docks: docks) }
          }
          install(slots: slots, docks: docks, sessions: sessions)
        }),
      DockTabKind(
        kind: editKind, systemImage: "pencil",
        content: { tab, context in EditResourceView(tab: tab, context: context, sessions: sessions) },
        onClose: { tab, context in
          sessions.edits[tab.id] = nil
          drop(tab.id, key: editKey, context: context, sessions: sessions)
        }),
      DockTabKind(
        kind: installKind, systemImage: "square.and.arrow.down",
        content: { tab, context in InstallChartTabView(tab: tab, context: context, sessions: sessions) },
        onClose: { tab, context in
          sessions.installs[tab.id] = nil
          drop(tab.id, key: installKey, context: context, sessions: sessions)
        }),
      DockTabKind(
        kind: upgradeKind, systemImage: "square.and.arrow.down",
        content: { tab, context in UpgradeChartTabView(tab: tab, context: context, sessions: sessions) },
        onClose: { tab, context in
          sessions.upgrades[tab.id] = nil
          drop(tab.id, key: upgradeKey, context: context, sessions: sessions)
        }),
    ]
  }

  private static func drop(_ tabId: String, key: String, context: DockContext, sessions: EditorSessions) {
    sessions.surfaces[tabId] = nil
    DockTabData.of(key, context: context).set(tabId, nil)
  }

  // MARK: Edit

  /// `createEditResourceTab`: the tab of the object, the one it has already when there is one.
  static func edit(_ object: ResourceObjectRef, docks: DockCenter) async {
    let dock = docks.store(for: object.clusterId)
    await dock.load()
    guard let context = dock.context else { return }
    let data = DockTabData.of(editKey, context: context)
    let entries = await data.entries() ?? [:]
    if let tab = dock.tabs.first(where: {
      $0.kind == editKind && entries[$0.id]?["resource"]?.stringValue == object.selfLink
    }) {
      dock.open()
      dock.selectTab(tab.id)
      return
    }
    let id = UUID().uuidString.lowercased()
    // The data first, so that the view of the new tab finds it.
    data.set(id, .object(["resource": .string(object.selfLink)]))
    dock.createTab(kind: editKind, title: "\(object.kind): \(object.name)", id: id, addNumber: false)
  }

  // MARK: Helm

  private static func install(slots: HelmEditorSlots, docks: DockCenter, sessions: EditorSessions) {
    slots.valuesEditor = { [weak docks] text, onError in
      AnyView(HelmValuesYAMLEditor(text: text, onError: onError, resources: docks?.resources))
    }
    slots.openInstall = { [weak docks] model in
      guard let docks else { return }
      openInstall(model, docks: docks, sessions: sessions)
    }
    slots.openUpgrade = { [weak docks] model in
      guard let docks else { return }
      Task { await openUpgrade(model, docks: docks, sessions: sessions) }
    }
  }

  static func openInstall(_ model: HelmInstallModel, docks: DockCenter, sessions: EditorSessions) {
    let dock = docks.store(for: model.clusterId)
    guard let context = dock.context else { return }
    let id = UUID().uuidString.lowercased()
    adopt(model, tabId: id, dock: dock, sessions: sessions)
    store(InstallChartData(model), tabId: id, context: context)
    dock.createTab(kind: installKind, title: "Helm Install: \(model.chart.fullName)", id: id, addNumber: false)
  }

  private static func adopt(_ model: HelmInstallModel, tabId: String, dock: DockStore, sessions: EditorSessions) {
    model.close = { [weak dock] in dock?.closeTab(tabId) }
    sessions.installs[tabId] = (dock.clusterId, model)
  }

  static func store(_ data: InstallChartData, tabId: String, context: DockContext) {
    DockTabData.of(installKey, context: context).set(tabId, data.stored)
  }

  /// Makes the model of a tab of an earlier run. False when the tab has no data.
  static func restoreInstall(_ tabId: String, context: DockContext, sessions: EditorSessions) async -> Bool {
    guard sessions.installs[tabId] == nil, context.resources?.messaging != nil else { return true }
    guard let entry = await DockTabData.of(installKey, context: context).entry(tabId) else { return true }
    guard let entry, let name = entry["name"]?.stringValue, let repo = entry["repo"]?.stringValue,
      let version = entry["version"]?.stringValue
    else { return false }
    await context.session?.loadNamespaces()
    guard sessions.installs[tabId] == nil else { return true }
    let model = HelmInstallModel(
      clusterId: context.clusterId, chart: HelmChart(name: name, version: version, repo: repo),
      namespaces: context.session?.allNamespaceNames ?? [], api: helmAPI(context.center.resources))
    model.namespace = entry["namespace"]?.stringValue ?? "default"
    model.releaseName = entry["releaseName"]?.stringValue ?? ""
    model.forceConflicts = entry["forceConflicts"] == .bool(true)
    model.restoredValues = entry["values"]?.stringValue
    model.onInstalled = { [weak center = context.center] update in
      center?.resources?.notifications?.showSuccess("Chart Release \(update.name) successfully created.")
    }
    let clusterId = context.clusterId
    model.onShowRelease = { [weak center = context.center] update in
      center?.shell?.navigator.navigate(
        toClusterPage: HelmRoutes.release(namespace: update.namespace, name: update.name), in: clusterId)
    }
    adopt(model, tabId: tabId, dock: context.dock, sessions: sessions)
    return true
  }

  private static func helmAPI(_ resources: ClusterResources?) -> any HelmAPI {
    HelmSidecarAPI(
      messaging: CurrentShellMessaging { @MainActor [weak resources] in resources?.messaging })
  }

  /// `createUpgradeChartTab`: the tab of the release, the one it has already when there is one.
  static func openUpgrade(_ model: HelmUpgradeModel, docks: DockCenter, sessions: EditorSessions) async {
    let dock = docks.store(for: model.clusterId)
    await dock.load()
    guard let context = dock.context else { return }
    let data = DockTabData.of(upgradeKey, context: context)
    let entries = await data.entries() ?? [:]
    let release = model.release
    if let tab = dock.tabs.first(where: {
      $0.kind == upgradeKind && entries[$0.id]?["releaseName"]?.stringValue == release.name
        && entries[$0.id]?["releaseNamespace"]?.stringValue == release.namespace
    }) {
      // The tab keeps what the user typed; only the page that asked learns of the upgrade.
      if let existing = sessions.upgrades[tab.id]?.model {
        existing.onUpgraded = model.onUpgraded
      } else {
        model.close = { [weak dock] in dock?.closeTab(tab.id) }
        sessions.upgrades[tab.id] = (dock.clusterId, model)
      }
      dock.open()
      dock.selectTab(tab.id)
      return
    }
    let id = UUID().uuidString.lowercased()
    model.close = { [weak dock] in dock?.closeTab(id) }
    sessions.upgrades[id] = (dock.clusterId, model)
    data.set(id, .object(["releaseName": .string(release.name), "releaseNamespace": .string(release.namespace)]))
    dock.createTab(kind: upgradeKind, title: "Helm Upgrade: \(release.name)", id: id, addNumber: false)
  }

  /// Makes the model of a tab of an earlier run. Returns why it cannot, or `nil`.
  static func restoreUpgrade(_ tabId: String, context: DockContext, sessions: EditorSessions) async -> String? {
    guard sessions.upgrades[tabId] == nil, context.resources?.messaging != nil else { return nil }
    guard let entry = await DockTabData.of(upgradeKey, context: context).entry(tabId) else { return nil }
    guard let name = entry?["releaseName"]?.stringValue, let namespace = entry?["releaseNamespace"]?.stringValue
    else { return "This upgrade cannot be restored." }
    let api = helmAPI(context.center.resources)
    do {
      let releases = try await api.releases(clusterId: context.clusterId, namespace: namespace)
      guard sessions.upgrades[tabId] == nil else { return nil }
      guard let release = releases.first(where: { $0.name == name }) else {
        return "The release \(name) is not in the namespace \(namespace)."
      }
      let model = HelmUpgradeModel(clusterId: context.clusterId, release: release, api: api)
      model.onUpgraded = { [weak center = context.center, weak model] _ in
        center?.resources?.notifications?.showSuccess(
          "Release \(name) successfully upgraded to version \(model?.selectedVersion?.version ?? "")")
      }
      model.close = { [weak dock = context.dock] in dock?.closeTab(tabId) }
      sessions.upgrades[tabId] = (context.clusterId, model)
      return nil
    } catch {
      return EditorFailure.describe(error)
    }
  }
}

/// The YAML editor of the values of a release or a chart, with the error of the YAML.
struct HelmValuesYAMLEditor: View {
  @Binding var text: String
  let onError: (String?) -> Void
  let resources: ClusterResources?
  @State private var errorLine: Int?

  var body: some View {
    YAMLEditor(
      text: text, settings: EditorSessions.settings(resources), errorLine: errorLine, focuses: false,
      onChange: { text = $0 }
    )
    .onChange(of: text, initial: true) { check() }
  }

  private func check() {
    do {
      _ = try YAMLCodec.loadAll(text)
      errorLine = nil
      onError(nil)
    } catch {
      errorLine = error.line
      onError(error.description)
    }
  }
}
