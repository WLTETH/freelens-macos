/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation
import SidecarClient
import SwiftUI
import Testing

@testable import AppFeatures

@Suite struct EntityAvatarStyleTests {
  /// Values of `seededColor` in the Electron app.
  @Test(arguments: [("", 61), ("some-cluster-local", 252), ("minikube-local", 237), ("Ünïcödé-😀", 260)])
  func hueMatchesTheElectronApp(seed: String, hue: Int) {
    #expect(EntityAvatarStyle.hue(for: seed) == hue)
  }

  /// Values of `computeDefaultShortName` in the Electron app.
  @Test(arguments: [
    ("minikube", "mi"), ("my cluster name here", "mcn"), ("kind-kind", "kk"), ("arn:aws@eks@prod", "aep"),
    ("a", "a"), ("👩‍👩‍👧x", "👩‍👩‍👧x"), ("-lead", "l"), (" lead", "l"), ("", "??"),
    ("ab-", "ab"), ("prod ", "pr"),
  ])
  func shortNameMatchesTheElectronApp(name: String, shortName: String) {
    #expect(EntityAvatarStyle.defaultShortName(for: name) == shortName)
  }

  @Test func readsHexColors() {
    #expect(EntityAvatarStyle.color(hex: "#fff") != nil)
    #expect(EntityAvatarStyle.color(hex: "#3d90ce") != nil)
    #expect(EntityAvatarStyle.color(hex: "#3d90ce80") != nil)
    #expect(EntityAvatarStyle.color(hex: "red") == nil)
    #expect(EntityAvatarStyle.color(hex: "#12345") == nil)
  }
}

@Suite struct CatalogEntitySummaryTests {
  static let cluster: JSONValue = [
    "apiVersion": "entity.k8slens.dev/v1alpha1", "kind": "KubernetesCluster",
    "metadata": ["uid": "c1", "name": "kind-kind", "source": "local", "labels": [:]],
    "spec": ["kubeconfigPath": "/k", "kubeconfigContext": "kind", "icon": ["background": "#123456"]],
    "status": ["phase": "connected"],
  ]

  @Test func readsACluster() throws {
    let entity = try #require(CatalogEntitySummary(json: Self.cluster))
    #expect(entity.uid == "c1")
    #expect(entity.isConnected)
    #expect(entity.displayShortName == "kk")
    #expect(entity.iconBackground == "#123456")
    #expect(entity.runAction == .navigate(.cluster(id: "c1")))
    #expect(entity.hotbarTooltip == "kind-kind (local)")
    #expect(entity.hotbarEntity == HotbarItem.Entity(uid: "c1", name: "kind-kind", source: "local", shortName: "kk"))
  }

  @Test func refusesAnEntityWithoutUid() {
    #expect(CatalogEntitySummary(json: ["kind": "General", "metadata": ["name": "x"]]) == nil)
  }

  @Test func runsAsItsCategoryDoes() {
    let general = CatalogEntitySummary(uid: "w", name: "Welcome Page", kind: "General", path: "/welcome")
    #expect(general.runAction == .navigate(.welcome))
    let link = CatalogEntitySummary(uid: "l", name: "Docs", kind: "WebLink", url: "https://freelens.app")
    #expect(link.runAction == .openURL(URL(string: "https://freelens.app")!))
    let other = CatalogEntitySummary(uid: "o", name: "Other", kind: "SomethingFromAnExtension")
    #expect(other.runAction == .delegate)
  }

  @Test func showsTheIconOfTheCategory() {
    var categories = CatalogCategories()
    let cluster = CatalogEntitySummary(uid: "c", name: "kind", kind: "KubernetesCluster")
    let other = CatalogEntitySummary(uid: "o", name: "Other", kind: "Thing", apiVersion: "example.com/v1")
    #expect(categories.symbol(for: cluster) == "helm")
    #expect(categories.symbol(for: other) == CatalogCategories.unknownSymbol)

    categories.add(.init(group: "example.com", kind: "Thing"), icon: "terminal")
    #expect(categories.symbol(for: other) == "terminal")
    categories.add(.init(group: "example.com", kind: "Thing"), icon: " <svg viewBox=\"0 0 1 1\"/>")
    #expect(categories.icon(for: other) == .svg(" <svg viewBox=\"0 0 1 1\"/>"))
    #expect(categories.symbol(for: other) == nil)
    categories.add(.init(group: "example.com", kind: "Thing"), icon: "no_such_icon")
    #expect(categories.symbol(for: other) == "questionmark.square.dashed")
    categories.remove(.init(group: "example.com", kind: "Thing"))
    #expect(categories.symbol(for: other) == CatalogCategories.unknownSymbol)
  }

  @Test func keepsTheShortNameOfTheEntity() {
    let entity = CatalogEntitySummary(uid: "c", name: "kind-kind", shortName: "K", kind: "KubernetesCluster")
    #expect(entity.displayShortName == "K")
    #expect(!entity.isConnected)
  }
}

@Suite struct SidebarTreeTests {
  static func item(
    _ id: String, parent: String? = nil, order: Double? = nil, key: String? = nil, inBlock: Double? = nil,
    active: Bool? = nil, visible: Bool? = nil, hidden: Bool? = nil
  ) -> SidebarItemRegistration {
    SidebarItemRegistration(
      id: id, parentId: parent, title: id, orderNumber: order, orderKey: key, orderNumberInBlock: inBlock,
      isActive: active, isVisible: visible, isHiddenInTree: hidden, action: {})
  }

  @Test func sortsByOrderNumberAndKeepsBlocksTogether() {
    let tree = SidebarTree.build([
      Self.item("network", order: 50),
      Self.item("ext-b", order: 40, key: "ext", inBlock: 2),
      Self.item("workloads", order: 20),
      Self.item("other", order: 40),
      Self.item("ext-a", order: 40, key: "ext", inBlock: 1),
      Self.item("last"),
    ])
    #expect(tree.map(\.id) == ["workloads", "ext-a", "ext-b", "other", "network", "last"])
  }

  @Test func aParentTakesItsStateFromItsChildren() throws {
    let tree = SidebarTree.build([
      Self.item("workloads", order: 10),
      Self.item("pods", parent: "workloads", order: 1, active: true),
      Self.item("jobs", parent: "workloads", order: 2, visible: false),
      Self.item("config", order: 20),
      Self.item("maps", parent: "config", order: 1, hidden: true),
      Self.item("empty", order: 30, visible: false),
    ])
    let workloads = try #require(tree.first { $0.id == "workloads" })
    #expect(workloads.isActive)
    #expect(workloads.isVisible)
    #expect(workloads.isExpandable)
    #expect(workloads.children.map(\.id) == ["pods", "jobs"])
    let config = try #require(tree.first { $0.id == "config" })
    #expect(config.isHiddenInTree)
    #expect(!config.isShownInTree)
    #expect(tree.first { $0.id == "empty" }?.isShownInTree == false)
  }

  @Test func movesAKeyOntoAnother() {
    let order = SidebarTree.order(
      moving: "network", onto: "workloads", items: ["workloads", "config", "network", "ext"],
      saved: ["workloads": 10, "config": 20, "network": 30, "removed": 40])
    #expect(order == ["network": 10, "workloads": 20, "config": 30, "removed": 40, "ext": 50])
  }

  @Test func movingOntoItselfChangesNothing() {
    #expect(SidebarTree.order(moving: "a", onto: "a", items: ["a"], saved: [:]) == nil)
  }
}

@Suite struct StatusBarLayoutTests {
  @Test @MainActor func putsTheFirstRightItemInTheCorner() {
    let items = [
      StatusBarItem(id: "r1") { EmptyView() }, StatusBarItem(id: "l1", position: .left) { EmptyView() },
      StatusBarItem(id: "r2") { EmptyView() }, StatusBarItem(id: "hidden", isVisible: false) { EmptyView() },
    ]
    let sides = StatusBarLayout.sides(of: items)
    #expect(sides.left.map(\.id) == ["l1"])
    #expect(sides.right.map(\.id) == ["r2", "r1"])
  }
}

@MainActor
@Suite struct ColorSeedTests {
  @Test func aMissingEntityIsLocal() {
    let item = HotbarItem(entity: .init(uid: "gone", name: "old"))
    #expect(HotbarIconButton.colorSeed(entity: nil, item: item) == "old-local")
  }

  @Test func aKnownEntityUsesItsSource() throws {
    let item = HotbarItem(entity: .init(uid: "c1", name: "stale"))
    let entity = try #require(CatalogEntitySummary(json: CatalogEntitySummaryTests.cluster))
    #expect(HotbarIconButton.colorSeed(entity: entity, item: item) == "kind-kind-local")
  }
}
