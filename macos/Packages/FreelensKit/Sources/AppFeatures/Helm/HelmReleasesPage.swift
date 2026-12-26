/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import DesignSystem
import Foundation
import KubeKit
import SwiftUI

/// Helm > Releases (`HelmReleases`): the releases of the selected namespaces, with their menu, and
/// the details of one.
struct HelmReleasesPage: View {
  let context: ResourceContext
  let api: any HelmAPI
  @State private var model: HelmReleasesModel
  @State private var editors = HelmEditorHost()

  init(context: ResourceContext, api: any HelmAPI) {
    self.context = context
    self.api = api
    _model = State(initialValue: HelmReleasesModel(clusterId: context.clusterId, api: api))
  }

  private var parameters: [String] { HelmRoutes.parameters(of: context.page, after: HelmRoutes.releases) }

  private var selected: HelmRelease? {
    model.release(namespace: parameters.first, name: parameters.dropFirst().first)
  }

  /// A path for a release that the list does not have yet, such as the one a fresh install opens.
  private var target: (namespace: String, name: String)? {
    guard parameters.count >= 2 else { return nil }
    return (parameters[0], parameters[1])
  }

  var body: some View {
    let selected = selected
    let session = context.session
    HelmListPage(
      context: context, title: "Releases", tableId: "helm_releases", searchPrompt: "Search Releases...",
      items: model.releases, state: model.state, columns: columns, searchFilters: Self.searchFilters,
      showsNamespaceSelector: true, info: info, actions: actions, rowName: { $0.name }, detailID: selected?.id,
      setDetail: { id in
        if let id, let release = model.releases.first(where: { $0.id == id }) {
          context.navigate(toPage: HelmRoutes.release(namespace: release.namespace, name: release.name))
        } else {
          context.navigate(toPage: HelmRoutes.releases)
        }
      }
    )
    .helmDetailPane(isPresented: target != nil && session.detailsLink == nil) {
      if let target {
        HelmReleaseDetailsView(
          context: context, api: api, namespace: target.namespace, name: target.name,
          menu: { release in menu(for: release) },
          upgrade: { release in startUpgrade(release) },
          saved: { await reload() }
        ) {
          context.navigate(toPage: HelmRoutes.releases)
        }
        .id("\(target.namespace)/\(target.name)")
      }
    }
    .helmEditors(context: context, api: api, host: editors)
    .task(id: context.clusterId) {
      let client = session.client
      await model.run(
        filter: { session.selection.filter },
        fingerprint: { filter in await HelmReleaseObjects.fingerprint(filter: filter, client: client) })
    }
    .onChange(of: session.selection.filter) {
      Task { await reload() }
    }
  }

  private func reload() async {
    await model.reload(filter: context.session.selection.filter)
  }

  // MARK: Columns

  enum Column {
    static let name = "name"
    static let namespace = "namespace"
    static let revision = "revision"
    static let chart = "chart"
    static let version = "version"
    static let appVersion = "app-version"
    static let status = "status"
    static let updated = "update"
  }

  static let searchFilters: [SearchFilter<HelmRelease>] = [
    { [$0.name] }, { [$0.namespace] }, { [$0.chartName()] }, { [$0.statusTitle] }, { [$0.version] },
  ]

  /// The color of a status (`release-status-colors`). The Electron styles name the pending statuses
  /// in camel case, which no status has, so they stay uncolored there; here they are the info color.
  static func tone(of status: String) -> StatusTone? {
    switch status.lowercased() {
    case "deployed": .success
    case "failed": .error
    case "deleting": .warning
    case "pending-install", "pending-upgrade", "pending-rollback": .info
    default: nil
    }
  }

  private var columns: [ListColumn<HelmRelease>] {
    let context = context
    return [
      ListColumn(id: Column.name, title: "Name", minWidth: 120, idealWidth: 220, sortKey: { .text($0.name) }) {
        ResourceCells.text($0.name)
      },
      ListColumn(
        id: Column.namespace, title: "Namespace", minWidth: 80, idealWidth: 140, sortKey: { .text($0.namespace) }
      ) { release in
        ResourceCells.namespaceBadge(release.namespace, context: context)
      },
      ListColumn(id: Column.chart, title: "Chart", minWidth: 100, idealWidth: 180, sortKey: { .text($0.chartName()) }) {
        ResourceCells.text($0.chartName())
      },
      ListColumn(
        id: Column.revision, title: "Revision", minWidth: 60, idealWidth: 80, sortKey: { .number(Double($0.revisionNumber)) }
      ) { ResourceCells.text($0.revision) },
      ListColumn(id: Column.version, title: "Version", minWidth: 60, idealWidth: 100) { ResourceCells.text($0.version) },
      ListColumn(id: Column.appVersion, title: "App Version", minWidth: 70, idealWidth: 100) {
        ResourceCells.text($0.appVersion)
      },
      ListColumn(id: Column.status, title: "Status", minWidth: 80, idealWidth: 110, sortKey: { .text($0.statusTitle) }) {
        ResourceCells.status($0.statusTitle, tone: Self.tone(of: $0.status))
      },
      ListColumn(
        id: Column.updated, title: "Updated", minWidth: 60, idealWidth: 80,
        sortKey: { .number($0.millisecondsSinceUpdate()) }
      ) { release in
        HelmUpdatedText(release: release)
      },
    ]
  }

  private var info: AnyView? {
    guard !model.failures.isEmpty else { return nil }
    let failures = model.failures
    return AnyView(
      Label("Failed to list helm releases", systemImage: "exclamationmark.triangle.fill")
        .labelStyle(.iconOnly)
        .foregroundStyle(StatusTone.warning.text)
        .help(failures.joined(separator: "\n"))
        .accessibilityLabel("Load errors")
        .accessibilityValue(failures.joined(separator: ", ")))
  }

  // MARK: Actions

  private var actions: ListActions<HelmRelease> {
    ListActions(
      rowMenu: { release in menu(for: release) },
      remove: { releases in
        for release in releases {
          try await model.remove(release, filter: context.session.selection.filter)
        }
      },
      customizeRemove: { releases in
        RemoveQuestion(message: Self.removeMessage(for: releases.map(\.name)), labelOk: "Remove")
      })
  }

  /// `renderRemoveDialogMessage`.
  static func removeMessage(for names: [String]) -> AttributedString {
    var builder = MessageBuilder()
    builder.plain("Remove ")
    builder.bold(names.joined(separator: ", "))
    builder.plain("?\nNote: StatefulSet Volumes won't be deleted automatically")
    return builder.message
  }

  /// The menu of a release (`HelmReleaseMenu`): Rollback from the second revision on, Upgrade and Remove.
  func menu(for release: HelmRelease) -> [ObjectMenuItem] {
    var items: [ObjectMenuItem] = []
    if release.revisionNumber > 1 {
      items.append(
        ObjectMenuItem(id: "rollback-helm-release", title: "Rollback", systemImage: "clock.arrow.circlepath") {
          context.navigate(toPage: HelmRoutes.releases)
          let rollback = HelmRollbackModel(clusterId: context.clusterId, release: release, api: api)
          rollback.onRolledBack = { await reload() }
          editors.present(rollback: rollback)
        })
    }
    items.append(
      ObjectMenuItem(id: "upgrade-helm-release", title: "Upgrade", systemImage: "arrow.clockwise") {
        startUpgrade(release)
      })
    items.append(
      ObjectMenuItem(
        id: "remove-helm-release", title: "Remove", systemImage: "trash", role: .destructive,
        action: context.confirm.withConfirmation(
          ConfirmRequest(
            message: Self.removeOneMessage(release.name), labelOk: "Remove", okRole: .destructive,
            ok: {
              context.navigate(toPage: HelmRoutes.releases)
              try await model.remove(release, filter: context.session.selection.filter)
            }))))
    return items
  }

  /// `Remove Helm Release <b>name</b>?`
  static func removeOneMessage(_ name: String) -> AttributedString {
    var builder = MessageBuilder()
    builder.plain("Remove Helm Release ")
    builder.bold(name)
    builder.plain("?")
    return builder.message
  }

  /// Opens the upgrade of a release and closes its details (`createUpgradeChartTab`).
  func startUpgrade(_ release: HelmRelease) {
    context.navigate(toPage: HelmRoutes.releases)
    editors.present(
      upgrade: HelmUpgradeModel(clusterId: context.clusterId, release: release, api: api), context: context,
      upgraded: { await reload() })
  }
}

/// How long ago a release changed, which keeps counting; the tooltip has the time.
struct HelmUpdatedText: View {
  let release: HelmRelease

  var body: some View {
    let date = release.updatedDate
    TimelineView(.periodic(from: .now, by: 30)) { timeline in
      Text(Self.text(date, now: timeline.date))
        .lineLimit(1)
        .help(date?.formatted(date: .complete, time: .standard) ?? "")
    }
  }

  static func text(_ date: Date?, now: Date) -> String {
    guard let date else { return "" }
    return KubeDuration.format(milliseconds: now.timeIntervalSince(date) * 1000, compact: true)
  }
}
