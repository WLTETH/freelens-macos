/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Testing

@testable import AppFeatures

@MainActor
@Suite struct SidebarHighlightTests {
  static var tree: [SidebarNode] {
    SidebarTree.build([
    SidebarTreeTests.item("workloads", order: 10),
    SidebarTreeTests.item("pods", parent: "workloads", order: 1, active: true),
    SidebarTreeTests.item("config", order: 20),
    SidebarTreeTests.item("maps", parent: "config", order: 1),
    ])
  }

  @Test func anOpenGroupShowsItsActivePage() {
    #expect(ClusterSidebarView.activeLeaf(in: Self.tree) { _ in true } == "pods")
  }

  @Test func aClosedGroupStandsForItsActivePage() {
    #expect(ClusterSidebarView.activeLeaf(in: Self.tree) { _ in false } == "workloads")
  }

  @Test func onlyTheClosedGroupOnThePathStandsIn() {
    let nested = SidebarTree.build([
      SidebarTreeTests.item("a", order: 1),
      SidebarTreeTests.item("b", parent: "a", order: 1),
      SidebarTreeTests.item("c", parent: "b", order: 1, active: true),
      SidebarTreeTests.item("d", parent: "b", order: 2),
    ])
    #expect(ClusterSidebarView.activeLeaf(in: nested) { $0 != "b" } == "b")
    #expect(ClusterSidebarView.activeLeaf(in: nested) { _ in true } == "c")
    #expect(ClusterSidebarView.activeLeaf(in: nested) { $0 == "a" } == "b")
    #expect(ClusterSidebarView.activeLeaf(in: nested) { _ in false } == "a")
  }

  @Test func nothingIsSelectedWithoutAnActivePage() {
    let none = SidebarTree.build([
      SidebarTreeTests.item("config", order: 20), SidebarTreeTests.item("maps", parent: "config", order: 1),
    ])
    #expect(ClusterSidebarView.activeLeaf(in: none) { _ in false } == nil)
  }
}

@Suite struct SidebarWidthRestoreTests {
  @Test func recordsOnlyAfterTheRestoreOfItsScope() {
    var restore = SidebarWidthRestore()
    #expect(!restore.mayRecord(for: "a"))
    restore.begin(scope: "a")
    #expect(!restore.mayRecord(for: "a"))
    restore.finish(scope: "a", current: "a")
    #expect(restore.mayRecord(for: "a"))
  }

  @Test func theOtherClusterDoesNotGetTheWidthOfTheFirst() {
    var restore = SidebarWidthRestore()
    restore.begin(scope: "a")
    restore.finish(scope: "a", current: "a")

    // The window switches to cluster b: the column still has the width of a.
    restore.switchScope(to: "b")
    #expect(!restore.mayRecord(for: "b"))
    restore.begin(scope: "b")
    // The sidebar of a goes away after the one of b appeared.
    restore.end(scope: "a")
    #expect(!restore.mayRecord(for: "b"))
    restore.finish(scope: "b", current: "b")
    #expect(restore.mayRecord(for: "b"))
    #expect(!restore.mayRecord(for: "a"))
  }

  @Test func aRestoreThatFinishesAfterAnotherSwitchIsIgnored() {
    var restore = SidebarWidthRestore()
    restore.begin(scope: "a")
    restore.switchScope(to: "b")
    restore.finish(scope: "a", current: "b")
    #expect(!restore.mayRecord(for: "a"))
    #expect(!restore.mayRecord(for: "b"))
  }

  @Test func theEndOfTheRestoredScopeStopsRecording() {
    var restore = SidebarWidthRestore()
    restore.begin(scope: "a")
    restore.finish(scope: "a", current: "a")
    restore.end(scope: "a")
    #expect(!restore.mayRecord(for: "a"))
  }
}
