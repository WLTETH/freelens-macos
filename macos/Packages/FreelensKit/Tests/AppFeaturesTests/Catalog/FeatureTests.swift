/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation
import SidecarClient
import Testing

@testable import AppFeatures

@MainActor
@Suite struct FavoritesTests {
  let shell = ShellModel(sidebarStorage: SidebarStorage(defaults: UserDefaults(suiteName: UUID().uuidString)!))

  func makeFeature(items: JSONValue = [], useShortNames: Bool = true) -> FavoritesFeature {
    let feature = FavoritesFeature(shell: shell)
    feature.state.setState(["items": items, "useShortNames": .bool(useShortNames)])
    return feature
  }

  var sidebar: [SidebarItemRegistration] {
    [
      SidebarItemRegistration(id: "sidebar-item-workloads", title: "Workloads", orderNumber: 30) {},
      SidebarItemRegistration(id: "sidebar-item-pods", parentId: "sidebar-item-workloads", title: "Pods", isActive: true) {},
      SidebarItemRegistration(id: "sidebar-item-deployments", parentId: "sidebar-item-workloads", title: "Deployments") {},
      SidebarItemRegistration(id: "sidebar-item-custom-resource-group-cert-manager.io/certificates", title: "Certificates") {},
    ]
  }

  @Test func addsWithTheTitleOfTheParent() {
    let feature = makeFeature()
    let store = feature.store
    store.add(sidebar[1], type: .static, allItems: sidebar)
    store.add(sidebar[2], type: .static, allItems: sidebar)
    store.add(sidebar[1], type: .static, allItems: sidebar)
    #expect(store.items.map(\.title) == ["Workloads - Pods", "Workloads - Deployments"])
    #expect(store.items.map(\.order) == [20, 30])
    store.toggle(sidebar[3], allItems: sidebar)
    #expect(store.items.last?.type == .crd)
    #expect(store.items.last?.title == "Certificates")
  }

  @Test func removesAndReorders() {
    let feature = makeFeature(items: [
      ["id": "b", "type": "static", "title": "B", "order": 30],
      ["id": "a", "type": "static", "title": "A", "order": 10],
      ["id": "c", "type": "static", "title": "C", "order": 20],
    ])
    let store = feature.store
    #expect(store.items.map(\.id) == ["a", "c", "b"])
    store.reorder(from: 0, to: 2)
    #expect(store.items.map(\.id) == ["c", "b", "a"])
    #expect(store.items.map(\.order) == [20, 30, 40])
    store.reorder(from: 0, to: 9)
    #expect(store.items.map(\.id) == ["c", "b", "a"])
    #expect(store.has("favorite-b"))
    store.remove("favorite-b")
    #expect(store.items.map(\.id) == ["c", "a"])
  }

  @Test func addsTheFavoritesGroupToTheSidebar() {
    let feature = makeFeature(
      items: [
        ["id": "sidebar-item-pods", "type": "static", "title": "Workloads - Pods", "order": 20],
        ["id": "sidebar-item-gone", "type": "crd", "title": "Gone", "order": 30],
      ], useShortNames: false)
    let items = feature.withFavorites(sidebar)
    let group = items.filter { $0.parentId == FavoritesStore.sidebarItemId }
    #expect(group.map(\.id) == ["favorites-overview-sidebar-item", "favorite-sidebar-item-pods"])
    #expect(group.map(\.title) == ["Overview", "Workloads - Pods"])
    #expect(group[1].isActive == true)
    #expect(items.first { $0.id == FavoritesStore.sidebarItemId }?.orderNumber == 0)
    #expect(feature.withFavorites(items).count == items.count)
    #expect(!feature.isAvailable(store(feature).items[1]))
  }

  func store(_ feature: FavoritesFeature) -> FavoritesStore { feature.store }

  @Test func keepsTheChildrenOfAPinnedItem() {
    let items = sidebar + [
      SidebarItemRegistration(
        id: "crd-cert", parentId: "sidebar-item-custom-resource-group-cert-manager.io/certificates",
        title: "Certificate", isHiddenInTree: true) {},
      SidebarItemRegistration(id: "crd-cert-v1", parentId: "crd-cert", title: "v1") {},
    ]
    let feature = makeFeature(items: [
      ["id": "sidebar-item-custom-resource-group-cert-manager.io/certificates", "type": "crd", "title": "C", "order": 20],
      ["id": "crd-cert-v1", "type": "crd", "title": "v1", "order": 30],
    ])
    let decorated = feature.withFavorites(items)
    let clone = "favorite-sidebar-item-custom-resource-group-cert-manager.io/certificates"
    let child = decorated.first { $0.parentId == clone }
    #expect(child?.id == clone + " > crd-cert")
    #expect(child?.isHiddenInTree == false)
    #expect(decorated.first { $0.parentId == clone + " > crd-cert" }?.id == clone + " > crd-cert > crd-cert-v1")
    #expect(Set(decorated.map(\.id)).count == decorated.count)
    // The pin of a copy unpins the item it shows.
    #expect(feature.store.has(clone + " > crd-cert > crd-cert-v1"))
    feature.store.toggle(child!, allItems: items)
    #expect(feature.store.items.last?.id == "crd-cert")
    #expect(feature.store.items.last?.title == "Certificates - Certificate")
  }

  /// The core items come from the cluster feature, not from `clusterSidebarItems`: a pin of one
  /// names its parent, and the overview finds and opens it.
  @Test func pinsABuiltInItem() throws {
    let feature = makeFeature()
    var opened: [String] = []
    shell.builtInClusterSidebarItems = { clusterId in
      [
        SidebarItemRegistration(id: "sidebar-item-workloads", title: "Workloads", orderNumber: 30) {},
        SidebarItemRegistration(id: "sidebar-item-pods", parentId: "sidebar-item-workloads", title: "Pods") {
          opened.append("pods in \(clusterId)")
        },
      ]
    }
    shell.clusterSidebarItems = []
    shell.navigator.navigate(to: .cluster(id: "c1"))
    let pods = try #require(feature.sidebarItems.first { $0.id == "sidebar-item-pods" })
    feature.store.toggle(pods, allItems: feature.sidebarItems)
    let favorite = try #require(feature.store.items.first)
    #expect(favorite.title == "Workloads - Pods")
    #expect(feature.isAvailable(favorite))
    feature.open(favorite)
    #expect(opened == ["pods in c1"])
  }

  @Test func usesTheShortNameByDefault() {
    let feature = makeFeature(items: [["id": "sidebar-item-pods", "type": "static", "title": "Workloads - Pods", "order": 20]])
    #expect(feature.withFavorites(sidebar).first { $0.id == "favorite-sidebar-item-pods" }?.title == "Pods")
  }
}

@MainActor
@Suite struct AddClusterTests {
  let messaging = FakeMessaging()
  let shell = ShellModel(sidebarStorage: SidebarStorage(defaults: UserDefaults(suiteName: UUID().uuidString)!))

  func connectedModel() async -> AddClusterModel {
    await shell.connect(to: messaging)
    return AddClusterModel(shell: shell, debounce: .milliseconds(1))
  }

  @Test func listsTheContextsAndTheirErrors() async {
    let model = await connectedModel()
    messaging.answer(
      "parse-pasted-kubeconfig kind: Config",
      with: ["contexts": [["name": "a"], ["name": "b", "error": "no user"], ["name": "a", "error": "again"]]])
    model.customConfig = "kind: Config\n"
    await waitUntil { !model.contexts.isEmpty }
    #expect(model.contexts.map(\.name) == ["a", "b"])
    #expect(model.allErrors == ["again", "no user"])
    #expect(model.addLabel == "Add clusters")
  }

  @Test func saysWhenThereAreNoContexts() async {
    let model = await connectedModel()
    messaging.answer("parse-pasted-kubeconfig {}", with: ["contexts": [], "error": "bad yaml"])
    model.customConfig = "  "
    await waitUntil { !model.errors.isEmpty }
    #expect(model.errors == ["bad yaml", "No contexts defined, either missing the \"contexts\" field, or it is empty."])
  }

  @Test func addsAndOpensTheCatalog() async {
    let model = await connectedModel()
    messaging.answer("add-pasted-kubeconfig x", with: ["callWasSuccessful": true])
    model.customConfig = "x"
    await model.addClusters()
    #expect(shell.navigator.current == .catalog())
    #expect(shell.notifications.notifications.last.map { String($0.message.characters) } == "Successfully added 0 new cluster(s)")
  }

  @Test func showsWhyItCannotAdd() async {
    let model = await connectedModel()
    messaging.answer("add-pasted-kubeconfig y", with: ["callWasSuccessful": false, "error": "disk full"])
    model.customConfig = "y"
    await model.addClusters()
    #expect(shell.navigator.current == .welcome)
    #expect(shell.notifications.notifications.last.map { String($0.message.characters) } == "Failed to add clusters: disk full")
  }
}

@Suite struct SemanticVersionTests {
  @Test func comparesByPrecedence() {
    #expect(SemanticVersion.isGreater("1.6.0", than: "1.5.9"))
    #expect(SemanticVersion.isGreater("v1.10.0", than: "1.9.0"))
    #expect(!SemanticVersion.isGreater("1.5.0", than: "1.5.0"))
    #expect(SemanticVersion.isGreater("1.5.0", than: "1.5.0-beta.1"))
    #expect(!SemanticVersion.isGreater("1.5.0-beta.1", than: "1.5.0"))
    #expect(SemanticVersion.isGreater("1.5.0-beta.10", than: "1.5.0-beta.2"))
    #expect(!SemanticVersion.isGreater("latest", than: "1.0.0"))
  }
}
