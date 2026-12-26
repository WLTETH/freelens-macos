/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import DesignSystem
import Foundation
import KubeKit
import SidecarClient
import Testing

@testable import AppFeatures

@MainActor
@Suite struct NodeMenuTests {
  typealias F = NodeFixtures

  func context(_ transport: ScriptedTransport = ScriptedTransport()) -> ResourceContext {
    ResourceKitFixtures.context(session: ResourceKitFixtures.session(transport: transport), page: "/nodes")
  }

  func menu(_ node: Node, _ context: ResourceContext, drains: NodeDrains = NodeDrains(), shell: NodeShellActions = NodeShellActions())
    -> [ObjectMenuItem]
  {
    NodeMenus.items(node, context: context, shell: shell, drains: drains)
  }

  @Test func offersCordonAndDrainOnASchedulableNode() {
    let items = menu(F.node(), context())
    #expect(items.map(\.title) == ["Cordon", "Drain"])
  }

  @Test func offersUncordonOnACordonedNode() {
    let items = menu(F.node(unschedulable: true), context())
    #expect(items.map(\.title) == ["Uncordon", "Drain"])
    #expect(items[0].isDisabled == false)
  }

  @Test func showsTheShellOnceTheDockSetsIt() throws {
    let shell = NodeShellActions()
    let context = context()
    #expect(menu(F.node(), context, shell: shell).map(\.title) == ["Cordon", "Drain"])
    var opened: [(String, String)] = []
    shell.open = { opened.append(($0, $1)) }
    let items = menu(F.node(), context, shell: shell)
    #expect(items.map(\.title) == ["Shell", "Cordon", "Drain"])
    try item("node-shell-menu", in: items).action()
    #expect(opened.count == 1 && opened[0] == ("c1", "n1"))
  }

  @Test func disablesUncordonWhileTheNodeDrains() {
    let drains = NodeDrains()
    drains.setInstallationId("me")
    let node = F.node(annotations: #""freelens.app/drain":"me""#, unschedulable: true)
    let items = menu(node, context(), drains: drains)
    #expect(items.map(\.title) == ["Uncordon", "Stop draining"])
    #expect(items[0].isDisabled)
    #expect(items[1].isDisabled == false)
  }

  @Test func letsOnlyTheInstallationThatDrainsStopTheDrain() {
    let drains = NodeDrains()
    drains.setInstallationId("me")
    let node = F.node(annotations: #""freelens.app/drain":"other""#, unschedulable: true)
    let items = menu(node, context(), drains: drains)
    #expect(items[1].title == "Stop draining")
    #expect(items[1].isDisabled)
  }

  @Test func cordonsWithAMergePatchOfTheSpec() async throws {
    let transport = ScriptedTransport { _ in (200, #"{"metadata":{"name":"n1"},"spec":{"unschedulable":true}}"#) }
    let context = context(transport)
    await NodeMenus.setUnschedulable(true, node: F.node(), context: context)
    let patch = try #require(transport.writes.first)
    #expect(patch.method == "PATCH")
    #expect(patch.path.hasSuffix("/api/v1/nodes/n1"))
    #expect(patch.headers["Content-Type"] == "application/merge-patch+json")
    #expect(try JSONValue.parse(try #require(patch.body)) == ["spec": ["unschedulable": true]])

    await NodeMenus.setUnschedulable(false, node: F.node(unschedulable: true), context: context)
    let second = try #require(transport.writes.last)
    #expect(try JSONValue.parse(try #require(second.body)) == ["spec": ["unschedulable": false]])
  }

  @Test func asksBeforeItDrains() async throws {
    let transport = ScriptedTransport()
    let context = context(transport)
    let drains = NodeDrains()
    let items = menu(F.node(), context, drains: drains)
    try item("node-drain-menu", in: items).action()
    #expect(try question(context) == "Are you sure you want to drain n1?")
    #expect(context.confirm.request?.labelOk == "Drain Node")
    #expect(transport.requests.isEmpty)
  }

  @Test func startsADrainOnlyWithAnInstallationId() {
    let notifications = NotificationStore()
    let context = context()
    let drains = NodeDrains()
    #expect(drains.start(node: "n1", context: context) == nil)
    #expect(notifications.notifications.isEmpty)
  }

  @Test func showsADrainInATabOfTheDockAndKeepsItsProgress() async throws {
    let transport = ScriptedTransport { request in
      let path = String(request.path.dropFirst(KubeClient.apiBase.count).prefix { $0 != "?" })
      switch (request.method, path) {
      case ("GET", "/api/v1/pods"): return (200, #"{"kind":"List","metadata":{"resourceVersion":"1"},"items":[]}"#)
      default: return (200, #"{"metadata":{"name":"n1"},"spec":{"unschedulable":true}}"#)
      }
    }
    let context = context(transport)
    let drains = NodeDrains()
    drains.setInstallationId("me")
    let docks = DockCenter(kinds: [NodeDrainDockTab.kind(drains: drains)])
    defer { withExtendedLifetime(docks) {} }
    let session = try #require(drains.start(node: "n1", context: context))
    let dock = docks.store(for: "c1")
    let tab = try #require(dock.selectedTab)
    #expect(tab.kind == "terminal" && tab.title == "Drain: n1 (2)" && dock.isOpen)
    #expect(tab.extra["nodeDrain"]?["node"] == "n1")
    #expect(docks.kind(for: tab) != nil)
    #expect(drains.session(tabId: tab.id) === session)
    await waitUntilLoaded { !session.isRunning }
    #expect(session.state == .drained)
    #expect(session.lines.last?.text == "node/n1 drained")
    dock.closeTab(tab.id)
    #expect(drains.session(tabId: tab.id) == nil)
  }

  @Test func stopsTheDrainWhenItsTabCloses() async throws {
    // The removal of the pod is refused for now, again and again, so the drain goes on until it is stopped.
    let transport = ScriptedTransport { request in
      let path = String(request.path.dropFirst(KubeClient.apiBase.count).prefix { $0 != "?" })
      switch (request.method, path) {
      case ("GET", "/api/v1/pods"):
        return (200, #"{"kind":"List","metadata":{"resourceVersion":"1"},"items":[{"metadata":{"name":"p","namespace":"default","uid":"u"}}]}"#)
      case ("DELETE", _): return (429, #"{"kind":"Status","code":429,"message":"later"}"#)
      default: return (200, #"{"metadata":{"name":"n1"},"spec":{"unschedulable":true}}"#)
      }
    }
    let context = context(transport)
    let drains = NodeDrains()
    drains.setInstallationId("me")
    let docks = DockCenter(kinds: [NodeDrainDockTab.kind(drains: drains)])
    defer { withExtendedLifetime(docks) {} }
    let sleep: @Sendable (Duration) async throws -> Void = { _ in try await Task.sleep(for: .milliseconds(5)) }
    let started = drains.start(node: "n1", context: context, sleep: sleep)
    let session = try #require(started)
    let dock = docks.store(for: "c1")
    await waitUntilLoaded { session.lines.contains { $0.isError } }
    dock.closeTab(try #require(dock.selectedTabId))
    await waitUntilLoaded { !session.isRunning }
    #expect(session.state == .stopped)
  }

  @Test func stopsTheDrainsOfAClusterThatDisconnects() async throws {
    // The removal of the pod is refused for now, again and again, so the drain goes on until it is stopped.
    let transport = ScriptedTransport { request in
      let path = String(request.path.dropFirst(KubeClient.apiBase.count).prefix { $0 != "?" })
      switch (request.method, path) {
      case ("GET", "/api/v1/pods"):
        return (200, #"{"kind":"List","metadata":{"resourceVersion":"1"},"items":[{"metadata":{"name":"p","namespace":"default","uid":"u"}}]}"#)
      case ("DELETE", _): return (429, #"{"kind":"Status","code":429,"message":"later"}"#)
      default: return (200, #"{"metadata":{"name":"n1"},"spec":{"unschedulable":true}}"#)
      }
    }
    let context = context(transport)
    let drains = NodeDrains()
    drains.setInstallationId("me")
    let frame = ClusterFrameModel(defaults: ResourceKitFixtures.defaults())
    frame.applyStateChange(["clusterId": "c1", "state": ["disconnected": false]])
    let docks = DockCenter(kinds: [NodeDrainDockTab.kind(drains: drains)], frame: frame)
    defer { withExtendedLifetime(docks) {} }
    let sleep: @Sendable (Duration) async throws -> Void = { _ in try await Task.sleep(for: .milliseconds(5)) }
    let started = drains.start(node: "n1", context: context, sleep: sleep)
    let session = try #require(started)
    let dock = docks.store(for: "c1")
    await waitUntilLoaded { session.lines.contains { $0.isError } }
    let tabId = try #require(dock.selectedTabId)
    frame.applyStateChange(["clusterId": "c1", "state": ["disconnected": true]])
    await waitUntilLoaded { !session.isRunning }
    #expect(session.state == .stopped)
    #expect(drains.session(tabId: tabId) == nil)
    #expect(dock.tab(tabId) != nil)
  }
}
