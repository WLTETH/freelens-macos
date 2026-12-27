/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import DesignSystem
import Foundation
import SidecarClient
import SwiftUI
import Testing

@testable import AppFeatures

@MainActor
func makeEntity(
  uid: String, name: String, kind: String = "KubernetesCluster", apiVersion: String = "entity.k8slens.dev/v1alpha1",
  source: String? = "local", phase: String? = "disconnected", labels: [String: String] = [:],
  metadata: [String: JSONValue] = [:], enabled: Bool? = nil
) -> CatalogEntitySummary {
  var meta: [String: JSONValue] = ["uid": .string(uid), "name": .string(name)]
  if let source { meta["source"] = .string(source) }
  meta["labels"] = .object(labels.mapValues(JSONValue.string))
  meta.merge(metadata) { $1 }
  var status: [String: JSONValue] = [:]
  if let phase { status["phase"] = .string(phase) }
  if let enabled { status["enabled"] = .bool(enabled) }
  let json: JSONValue = [
    "apiVersion": .string(apiVersion), "kind": .string(kind), "metadata": .object(meta),
    "status": .object(status), "spec": [:],
  ]
  return CatalogEntitySummary(json: json)!
}

@MainActor
@Suite struct CatalogRegistryTests {
  let shell = ShellModel(sidebarStorage: SidebarStorage(defaults: UserDefaults(suiteName: UUID().uuidString)!))

  func makeFeature() -> CatalogFeature {
    CatalogFeature(shell: shell, defaults: UserDefaults(suiteName: UUID().uuidString)!)
  }

  @Test func hasTheBuiltInCategoriesInTheirOrder() {
    let feature = makeFeature()
    #expect(feature.registry.filteredCategories.map(\.name) == ["General", "Clusters", "Web Links"])
    #expect(feature.registry.filteredCategories.map(\.id) == [
      "entity.k8slens.dev/General", "entity.k8slens.dev/KubernetesCluster", "entity.k8slens.dev/WebLink",
    ])
  }

  @Test func namesTablesAsTheElectronCatalog() {
    #expect(CatalogBuiltIns.webLinks.tableId == "catalog-items-WebLinks")
    #expect(CatalogBuiltIns.clusters.tableId == "catalog-items-Clusters")
    let named = CatalogCategory(group: "a", kind: "B", name: "My Own Things", icon: "x")
    #expect(named.tableId == "catalog-items-MyOwn Things")
  }

  @Test func showsOnlyEntitiesOfAKnownCategoryVersion() {
    let feature = makeFeature()
    shell.setEntities([
      makeEntity(uid: "a", name: "a"),
      makeEntity(uid: "b", name: "b", apiVersion: "entity.k8slens.dev/v1beta9"),
      makeEntity(uid: "c", name: "c", kind: "Thing", apiVersion: "example.com/v1"),
    ])
    #expect(feature.entities(in: nil).map(\.uid) == ["a"])
    feature.registry.add(CatalogCategory(group: "example.com", kind: "Thing", name: "Things", icon: "x", versions: ["v1"]))
    #expect(feature.entities(in: nil).map(\.uid) == ["a", "c"])
    let remove = feature.registry.addEntityFilter { $0.uid != "a" }
    #expect(feature.entities(in: nil).map(\.uid) == ["c"])
    remove()
    #expect(feature.entities(in: CatalogBuiltIns.clusters).map(\.uid) == ["a"])
  }

  @Test func givesTheShellTheIconsOfExtensionCategories() {
    let feature = makeFeature()
    let entity = makeEntity(uid: "t", name: "t", kind: "Thing", apiVersion: "example.com/v1")
    #expect(shell.categories.symbol(for: entity) == CatalogCategories.unknownSymbol)
    let remove = feature.registry.add(
      CatalogCategory(group: "example.com", kind: "Thing", name: "Things", icon: "<svg viewBox=\"0 0 1 1\"/>"))
    #expect(shell.categories.icon(for: entity) == .svg("<svg viewBox=\"0 0 1 1\"/>"))
    remove()
    #expect(shell.categories.symbol(for: entity) == CatalogCategories.unknownSymbol)
    #expect(shell.categories.symbol(for: makeEntity(uid: "c", name: "c")) == "helm")
  }

  @Test func ordersTheColumnsOfClustersByPriority() {
    let feature = makeFeature()
    let ids = CatalogColumns.columns(for: CatalogBuiltIns.clusters, registry: feature.registry).map(\.id)
    #expect(ids == ["name", "source", "labels", "version", "distro", "status"])
    #expect(CatalogColumns.columns(for: nil, registry: feature.registry).map(\.id) == [
      "name", "kind", "source", "labels", "status",
    ])
    #expect(CatalogColumns.columns(for: CatalogBuiltIns.webLinks, registry: feature.registry).map(\.id) == [
      "name", "source", "labels", "status",
    ])
  }

  @Test func hidesUnknownVersionsInTheClusterColumns() {
    let feature = makeFeature()
    let columns = CatalogColumns.columns(for: CatalogBuiltIns.clusters, registry: feature.registry)
    let version = columns.first { $0.id == "version" }!
    #expect(version.value(makeEntity(uid: "a", name: "a", metadata: ["kubeVersion": "unknown"])) == "")
    #expect(version.value(makeEntity(uid: "a", name: "a", metadata: ["kubeVersion": "v1.31.0"])) == "v1.31.0")
  }

  @Test func offersTheMenuOfAClusterByItsPhaseAndSource() {
    let feature = makeFeature()
    let local = feature.registry.contextMenuItems(for: makeEntity(uid: "a", name: "a", phase: "connected"))
    #expect(local.map(\.title) == ["Settings", "Disconnect", "Remove"])
    let synced = feature.registry.contextMenuItems(
      for: makeEntity(uid: "b", name: "b", source: "kubeconfig", phase: "disconnected"))
    #expect(synced.map(\.title) == ["Connect"])
    let unknown = feature.registry.contextMenuItems(for: makeEntity(uid: "c", name: "c", source: nil, phase: "deleting"))
    #expect(unknown.map(\.title) == ["Settings"])
  }

  @Test func asksBeforeDeletingAWebLink() {
    let feature = makeFeature()
    let weblink = makeEntity(uid: "w", name: "Docs", kind: "WebLink", phase: "available")
    let items = feature.normalizedMenuItems(for: weblink)
    #expect(items.map(\.title) == ["Delete"])
    items[0].action()
    #expect(feature.confirm.request.map { String($0.message.characters) } == "Remove Web Link \"Docs\" from Freelens?")
  }

  @Test func filtersTheAddMenu() {
    let feature = makeFeature()
    #expect(feature.registry.addMenuItems(for: CatalogBuiltIns.clusters).map(\.title) == [
      "Add from kubeconfig", "Sync kubeconfig(s)",
    ])
    #expect(feature.registry.addMenuItems(for: CatalogBuiltIns.clusters).filter(\.isDefault).map(\.title) == [
      "Sync kubeconfig(s)"
    ])
    feature.registry.addAddMenuFilter(categoryId: CatalogBuiltIns.clusters.id) { $0.title != "Sync kubeconfig(s)" }
    #expect(feature.registry.addMenuItems(for: CatalogBuiltIns.clusters).map(\.title) == ["Add from kubeconfig"])
    #expect(feature.registry.addMenuItems(for: CatalogBuiltIns.general).isEmpty)
  }

  @Test func ordersTheDetailSectionsByOrderNumber() {
    let feature = makeFeature()
    let entity = makeEntity(uid: "a", name: "a")
    feature.registry.addDetailItem(
      CatalogDetailItem(kind: "KubernetesCluster", apiVersions: ["entity.k8slens.dev/v1alpha1"], orderNumber: 10) {
        _ in AnyView(EmptyView())
      })
    #expect(feature.registry.detailItems(for: entity).map(\.orderNumber) == [10, 40])
  }

  @Test func togglesTheDetailsAsAClickOnARow() {
    let feature = makeFeature()
    let a = makeEntity(uid: "a", name: "a")
    let b = makeEntity(uid: "b", name: "b")
    shell.setEntities([a, b])
    feature.rowClicked(a)
    #expect(shell.navigator.current == .cluster(id: "a"))
    #expect(feature.detailsEntityId == nil)
    feature.detailsEntityId = "a"
    feature.rowClicked(b)
    #expect(feature.detailsEntityId == "b")
    feature.rowClicked(b)
    #expect(feature.detailsEntityId == nil)
  }

  @Test func remembersTheLastTab() {
    let defaults = UserDefaults(suiteName: UUID().uuidString)!
    let feature = CatalogFeature(shell: shell, defaults: defaults)
    feature.follow(route: .catalog())
    #expect(feature.activeTab == "browse")
    feature.follow(route: .catalog(group: "entity.k8slens.dev", kind: "WebLink"))
    #expect(feature.activeCategory?.name == "Web Links")
    feature.follow(route: .catalog())
    #expect(feature.activeCategory?.name == "Web Links")
    feature.selectTab(nil)
    #expect(shell.navigator.current == .catalog(group: "browse"))
    feature.follow(route: shell.navigator.current)
    #expect(feature.activeTab == "browse")
    #expect(feature.activeCategory == nil)
  }

  @Test func readsLabelsAndStatus() {
    let entity = makeEntity(uid: "a", name: "a", labels: ["b": "2", "a": "1", "10": "x", "2": "y"], enabled: false)
    #expect(entity.labelTexts == ["2=y", "10=x", "a=1", "b=2"])
    #expect(!entity.isEnabled)
    #expect(makeEntity(uid: "b", name: "b").isEnabled)
    #expect(makeEntity(uid: "c", name: "c", source: nil).sourceText == "unknown")
  }
}

@MainActor
@Suite struct CatalogStoreTests {
  @Test func addsSyncPathsAsTheElectronApp() {
    let store = SyncedCoreStore(configName: "lens-user-store")
    store.setState(["preferences": [:]])
    let access = UserPreferencesAccess(store: store, homeDirectory: "/Users/me")
    #expect(access.syncPaths == ["/Users/me/.kube"])
    access.addSyncPaths(["/Users/me/.kube"])
    #expect(store.state?["preferences"]?.objectValue?.keys.contains("syncKubeconfigEntries") == false)
    access.addSyncPaths(["/tmp/a"])
    #expect(access.syncPaths == ["/Users/me/.kube", "/tmp/a"])
    #expect(
      store.state?["preferences"]?["syncKubeconfigEntries"] == [["filePath": "/Users/me/.kube"], ["filePath": "/tmp/a"]])
  }

  @Test func storesHiddenColumns() {
    let store = SyncedCoreStore(configName: "lens-user-store")
    store.setState(["preferences": ["theme": "dark"]])
    let access = UserPreferencesAccess(store: store)
    var hidden = access.hiddenColumns
    hidden.toggle(tableId: "catalog-items", column: "labels")
    access.setHiddenColumns(hidden)
    #expect(store.state?["preferences"]?["hiddenTableColumns"] == [["catalog-items", ["labels"]]])
    #expect(store.state?["preferences"]?["theme"] == "dark")
    #expect(access.hiddenColumns.isHidden(tableId: "catalog-items", columns: ["labels"]))
    hidden.toggle(tableId: "catalog-items", column: "labels")
    access.setHiddenColumns(hidden)
    #expect(store.state?["preferences"]?.objectValue?.keys.contains("hiddenTableColumns") == false)
  }

  @Test func addsAndRemovesWebLinks() {
    let store = SyncedCoreStore(configName: "lens-weblink-store")
    store.setState(["weblinks": []])
    let weblinks = WeblinkStore(store: store)
    weblinks.add(name: "", url: "https://example.com", id: "1")
    weblinks.add(name: "Docs", url: "https://docs.example.com", id: "2")
    #expect(store.state?["weblinks"] == [
      ["id": "1", "name": "https://example.com", "url": "https://example.com"],
      ["id": "2", "name": "Docs", "url": "https://docs.example.com"],
    ])
    weblinks.remove(id: "1")
    #expect(store.state?["weblinks"]?.arrayValue?.count == 1)
  }

  @Test func changesNothingBeforeTheStoreLoads() {
    let store = SyncedCoreStore(configName: "lens-weblink-store")
    WeblinkStore(store: store).add(name: "a", url: "https://a", id: "1")
    #expect(store.state == nil)
  }

  @Test func acceptsAbsoluteURLsOnly() {
    #expect(WeblinkAddSheet.isValidURL("https://example.com"))
    #expect(WeblinkAddSheet.isValidURL("mailto:me@example.com"))
    #expect(!WeblinkAddSheet.isValidURL("example.com"))
    #expect(!WeblinkAddSheet.isValidURL(""))
    #expect(!WeblinkAddSheet.isValidURL("1http://x"))
  }
}

@MainActor
@Suite struct DeleteClusterDialogStateTests {
  func state(
    contexts: [String], current: String, context: String = "a", isLocal: Bool = false
  ) -> DeleteClusterDialogState {
    DeleteClusterDialogState(
      clusterId: "id", kubeConfigPath: "/Users/me/.kube/config", contextName: context,
      currentContext: current, contexts: contexts, isInLocalKubeconfig: isLocal, showContextSwitch: current == context)
  }

  @Test func warnsAsTheElectronDialog() {
    #expect(state(contexts: ["a", "b"], current: "a", isLocal: true).warning == .internalKubeconfig)
    #expect(state(contexts: ["a"], current: "a").warning == .lastContext)
    #expect(state(contexts: ["a", "b"], current: "a").warning == .currentContext)
    #expect(state(contexts: ["a", "b"], current: "b").warning == .fileChange)
  }

  @Test func needsANewContextWhenItSwitches() {
    var current = state(contexts: ["a", "b"], current: "a")
    #expect(current.showContextSwitch)
    #expect(current.isDeleteDisabled)
    current.newCurrentContext = "b"
    #expect(!current.isDeleteDisabled)
    #expect(!state(contexts: ["a"], current: "a").isDeleteDisabled)
    #expect(!state(contexts: ["a", "b"], current: "b").isDeleteDisabled)
  }

  /// The message names the context, as `cluster.getMeta().name` does, not the name the catalog shows.
  @Test func namesTheContextAndTheKubeconfig() {
    #expect(
      String(state(contexts: ["minikube"], current: "minikube", context: "minikube").message.characters)
        == "Delete the minikube context from /Users/me/.kube/config?")
    #expect(
      String(state(contexts: ["a"], current: "a", context: "minikube", isLocal: true).message.characters)
        == "Delete the minikube context from Freelens's internal kubeconfig?")
  }
}

@MainActor
@Suite struct DeleteClusterFlowTests {
  let messaging = FakeMessaging()
  let shell = ShellModel(sidebarStorage: SidebarStorage(defaults: UserDefaults(suiteName: UUID().uuidString)!))

  /// Remove on a cluster whose context is the current one: the dialog asks for a new current
  /// context, then main marks the cluster, edits the kubeconfig, deletes the cluster and clears
  /// the mark, in that order.
  @Test func deletesTheContextOfACluster() async throws {
    let feature = CatalogFeature(shell: shell, defaults: UserDefaults(suiteName: UUID().uuidString)!)
    messaging.answer(
      "get-cluster-by-id c1",
      with: ["name": "Development", "kubeConfigPath": "/Users/me/.kube/config", "contextName": "kind"])
    messaging.answer(
      "cluster-kubeconfig-contexts c1", with: ["currentContext": "kind", "contexts": [["name": "kind"], ["name": "other"]]])
    messaging.answer("app-paths ", with: ["userData": "/Users/me/Library/Application Support/Freelens"])
    await shell.connect(to: messaging)

    await feature.openDeleteClusterDialog(clusterId: "c1")
    var state = try #require(feature.deleteCluster)
    #expect(String(state.message.characters) == "Delete the kind context from /Users/me/.kube/config?")
    #expect(state.warning == .currentContext)
    #expect(state.isDeleteDisabled)
    #expect(state.otherContexts == ["other"])
    state.newCurrentContext = "other"
    feature.deleteCluster = state

    let before = messaging.requests.count
    await feature.deleteClusterConfirmed(state)
    let flow = messaging.requests.dropFirst(before).filter { !$0.channel.hasPrefix("core-persistent-storage") }
    #expect(flow.map(\.channel) == [
      "set-cluster-as-deleting", "remove-cluster-context-from-kubeconfig", "delete-cluster", "clear-cluster-as-deleting",
    ])
    #expect(
      flow.dropFirst().first?.payload == [
        "clusterId": "c1", "kubeConfigPath": "/Users/me/.kube/config", "newCurrentContext": "other",
      ])
    #expect(feature.deleteCluster == nil)
    shell.disconnect()
  }
}
