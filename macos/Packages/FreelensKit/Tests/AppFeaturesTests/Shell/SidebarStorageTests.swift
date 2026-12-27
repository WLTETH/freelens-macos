/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation
import Testing

@testable import AppFeatures

@MainActor
@Suite struct SidebarStorageTests {
  let suiteName = "SidebarStorageTests.\(UUID().uuidString)"

  func makeDefaults() -> UserDefaults {
    let defaults = UserDefaults(suiteName: suiteName)!
    defaults.removePersistentDomain(forName: suiteName)
    return defaults
  }

  @Test func eachClusterKeepsItsOwnState() {
    let storage = SidebarStorage(defaults: makeDefaults())
    storage.toggleExpanded("workloads", in: "cluster-a")
    storage.setWidth(320, for: "cluster-a")
    #expect(storage.isExpanded("workloads", in: "cluster-a"))
    #expect(!storage.isExpanded("workloads", in: "cluster-b"))
    #expect(storage.state(for: "cluster-b").width == ShellSidebarWidth.default)
    #expect(storage.state(for: "cluster-a").width == 320)
  }

  @Test func keepsTheStateAcrossLaunches() {
    let defaults = makeDefaults()
    SidebarStorage(defaults: defaults).toggleExpanded("config", in: "cluster-a")
    #expect(SidebarStorage(defaults: defaults).isExpanded("config", in: "cluster-a"))
  }

  @Test func pagesOutsideClustersShareOneScope() {
    #expect(SidebarStorage.scope(for: .catalog()) == SidebarStorage.appScope)
    #expect(SidebarStorage.scope(for: .preferences()) == SidebarStorage.appScope)
    #expect(SidebarStorage.scope(for: .cluster(id: "c1", page: "/pods")) == "c1")
  }
}

@MainActor
@Suite struct ClusterSidebarSelectionTests {
  @Test func selectsTheDeepestActiveItem() {
    let nodes = SidebarTree.build([
      SidebarTreeTests.item("workloads", order: 10),
      SidebarTreeTests.item("pods", parent: "workloads", order: 1, active: true),
      SidebarTreeTests.item("config", order: 20),
      SidebarTreeTests.item("maps", parent: "config", order: 1),
    ])
    #expect(ClusterSidebarView.activeLeaf(in: nodes) == "pods")
    #expect(ClusterSidebarView.find("maps", in: nodes)?.registration.parentId == "config")
    #expect(ClusterSidebarView.find("nothing", in: nodes) == nil)
  }
}
