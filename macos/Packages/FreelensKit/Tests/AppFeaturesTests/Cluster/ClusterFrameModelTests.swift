/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation
import SidecarClient
import Testing

@testable import AppFeatures

@MainActor
@Suite struct ClusterFrameModelTests {
  static let ready: JSONValue = [
    "online": true, "disconnected": false, "accessible": true, "ready": true, "isAdmin": true,
    "allowedNamespaces": ["default"], "resourcesToShow": ["nodes", "pods"], "knownResources": [],
    "isGlobalWatchEnabled": false,
  ]
  static let connecting: JSONValue = ["online": false, "disconnected": true, "accessible": false, "ready": false]

  static func defaults() -> UserDefaults {
    let suite = "ClusterFrameModelTests.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite)!
    defaults.removePersistentDomain(forName: suite)
    return defaults
  }

  static func sidecar(states: JSONValue = []) -> FakeMessaging {
    let messaging = FakeMessaging()
    messaging.answer("initial-cluster-state-sync ", with: states)
    messaging.answer(
      "core-persistent-storage-state lens-cluster-store",
      with: [
        "callWasSuccessful": true,
        "response": [
          "clusters": [
            [
              "id": "c1", "contextName": "kind-kind", "accessibleNamespaces": [],
              "metadata": ["version": "v1.31.0", "distribution": "kind"],
            ]
          ]
        ],
      ])
    messaging.answer(
      "core-persistent-storage-state lens-user-store",
      with: [
        "callWasSuccessful": true,
        "response": ["preferences": ["clusterPageMenuOrder": ["sidebar-item-events": 5, "other": "x"]]],
      ])
    return messaging
  }

  static func shell(open clusterId: String? = nil, entities: [String] = ["c1"]) -> ShellModel {
    let shell = ShellModel(navigator: Navigator(), sidebarStorage: SidebarStorage(defaults: defaults()))
    shell.setEntities(
      entities.map { CatalogEntitySummary(uid: $0, name: "name-\($0)", kind: "KubernetesCluster", phase: "connected") })
    if let clusterId { shell.navigator.navigate(to: .cluster(id: clusterId)) }
    return shell
  }

  func activations(_ messaging: FakeMessaging) -> [JSONValue] {
    messaging.requests.filter { $0.channel == "activate-cluster" }.map(\.payload)
  }

  func visible(_ messaging: FakeMessaging) -> [JSONValue] {
    messaging.state.withLock { $0.sent }.filter { $0.0 == "cluster-visibility" }.map(\.1)
  }

  @Test func tellsMainWhichClusterIsVisibleOnceItIsReady() async {
    let messaging = Self.sidecar()
    let shell = Self.shell(open: "c1")
    let frame = ClusterFrameModel(defaults: Self.defaults())
    frame.attach(to: shell)
    frame.connect(messaging: messaging, proxy: nil)
    await waitUntil { !activations(messaging).isEmpty }
    // Not ready yet: nothing is visible.
    #expect(visible(messaging).isEmpty)

    messaging.push(["clusterId": "c1", "state": Self.ready], on: "cluster-state-sync")
    await waitUntil { !visible(messaging).isEmpty }
    #expect(visible(messaging) == [.string("c1")])

    // The cluster that stops being ready stays announced: the view stays.
    messaging.push(["clusterId": "c1", "state": Self.connecting], on: "cluster-state-sync")
    await waitUntil { !frame.isReady("c1") }
    try? await Task.sleep(for: .milliseconds(30))
    #expect(visible(messaging) == [.string("c1")])

    // Leaving the cluster view says that none is visible.
    shell.navigator.navigate(to: .catalog())
    await waitUntil { visible(messaging).count == 2 }
    #expect(visible(messaging) == [.string("c1"), .null])

    messaging.push(["clusterId": "c1", "state": Self.ready], on: "cluster-state-sync")
    await waitUntil { frame.isReady("c1") }

    // Coming back sends the cluster again, with no repeat while it stays.
    shell.navigator.navigate(to: .cluster(id: "c1"))
    await waitUntil { visible(messaging).count == 3 }
    shell.navigator.navigate(to: .cluster(id: "c1", page: "/pods"))
    try? await Task.sleep(for: .milliseconds(30))
    #expect(visible(messaging) == [.string("c1"), .null, .string("c1")])
    frame.disconnect()
  }

  @Test func manageProxySettingsOpensTheProxyTab() {
    let shell = Self.shell(open: "c1")
    let feature = ClusterFeature(shell: shell, defaults: Self.defaults())
    feature.install()
    feature.frame.openEntitySettings("c1", "proxy")
    #expect(shell.navigator.current == .entitySettings(entityId: "c1", tab: "proxy"))
  }

  @Test func loadsTheStatesOfTheClusters() async {
    let messaging = Self.sidecar(states: [["clusterId": "c1", "state": Self.ready]])
    let frame = ClusterFrameModel(defaults: Self.defaults())
    frame.connect(messaging: messaging, proxy: nil)
    await waitUntil { frame.states["c1"] != nil }
    #expect(frame.isReady("c1"))
    #expect(!frame.isReady("c2"))
    frame.disconnect()
  }

  @Test func aChangeThatArrivesBeforeTheAnswerIsNewer() async {
    let messaging = Self.sidecar(states: [["clusterId": "c1", "state": Self.ready]])
    let change: JSONValue = ["clusterId": "c1", "state": Self.connecting]
    messaging.state.withLock { $0.beforeAnswer = { messaging.push(change, on: "cluster-state-sync") } }
    let frame = ClusterFrameModel(defaults: Self.defaults())
    frame.connect(messaging: messaging, proxy: nil)
    await waitUntil { frame.states["c1"] != nil }
    // Let the answer arrive too.
    await waitUntil { messaging.hasDeliveredEverything && messaging.requests.contains { $0.channel == "initial-cluster-state-sync" } }
    try? await Task.sleep(for: .milliseconds(20))
    #expect(!frame.isReady("c1"))
    frame.disconnect()
  }

  @Test func followsTheChangesOfAState() async {
    let messaging = Self.sidecar()
    let frame = ClusterFrameModel(defaults: Self.defaults())
    frame.connect(messaging: messaging, proxy: nil)
    await waitUntil { messaging.requests.contains { $0.channel == "initial-cluster-state-sync" } }
    messaging.push(["clusterId": "c1", "state": Self.ready], on: "cluster-state-sync")
    await waitUntil { frame.isReady("c1") }
    #expect(frame.isReady("c1"))
    messaging.push(["clusterId": "c1", "state": Self.connecting], on: "cluster-state-sync")
    await waitUntil { !frame.isReady("c1") }
    #expect(!frame.isReady("c1"))
    frame.disconnect()
  }

  @Test func readsTheClusterStoreAndTheSavedMenuOrder() async {
    let frame = ClusterFrameModel(defaults: Self.defaults())
    frame.connect(messaging: Self.sidecar(), proxy: nil)
    await waitUntil { frame.records["c1"] != nil && !frame.savedMenuOrder.isEmpty }
    #expect(frame.records["c1"]?.version == "v1.31.0")
    #expect(frame.records["c1"]?.contextName == "kind-kind")
    #expect(frame.savedMenuOrder == ["sidebar-item-events": 5])
    frame.disconnect()
  }

  @Test func openingAClusterConnectsItOnce() async {
    let messaging = Self.sidecar()
    let shell = Self.shell(open: "c1")
    let frame = ClusterFrameModel(defaults: Self.defaults())
    frame.attach(to: shell)
    frame.connect(messaging: messaging, proxy: nil)
    await waitUntil { !activations(messaging).isEmpty }
    #expect(activations(messaging) == [["clusterId": "c1", "force": false]])

    // Another page of the same cluster does not connect it again.
    shell.navigator.navigate(to: .cluster(id: "c1", page: "/pods"))
    try? await Task.sleep(for: .milliseconds(50))
    #expect(activations(messaging).count == 1)

    // Leaving the cluster and coming back does, as the view of the cluster opens again.
    shell.navigator.navigate(to: .catalog())
    // Two moves the model sees at once are one: wait until it has seen the view close.
    await waitUntil { frame.openedClusterId == nil }
    shell.navigator.navigate(to: .cluster(id: "c1"))
    await waitUntil { activations(messaging).count == 2 }
    #expect(activations(messaging).count == 2)
    frame.disconnect()
  }

  @Test func aClusterOpenedBeforeTheSidecarIsConnectedWhenTheSidecarIsReady() async {
    let messaging = Self.sidecar()
    let shell = Self.shell(open: "c1")
    let frame = ClusterFrameModel(defaults: Self.defaults())
    frame.attach(to: shell)
    try? await Task.sleep(for: .milliseconds(30))
    #expect(activations(messaging).isEmpty)
    frame.connect(messaging: messaging, proxy: nil)
    await waitUntil { !activations(messaging).isEmpty }
    #expect(activations(messaging).count == 1)
    frame.disconnect()
  }

  @Test func anUnknownClusterGoesToTheCatalog() async {
    let shell = Self.shell(open: "missing")
    let frame = ClusterFrameModel(defaults: Self.defaults())
    frame.attach(to: shell)
    await waitUntil { shell.navigator.current.clusterId == nil }
    #expect(shell.navigator.current == .catalog())
  }

  @Test func waitsForTheCatalogBeforeJudgingTheCluster() async {
    let messaging = Self.sidecar()
    let shell = Self.shell(open: "c1", entities: [])
    let frame = ClusterFrameModel(defaults: Self.defaults())
    frame.attach(to: shell)
    frame.connect(messaging: messaging, proxy: nil)
    try? await Task.sleep(for: .milliseconds(30))
    #expect(shell.navigator.current.clusterId == "c1")
    shell.setEntities([CatalogEntitySummary(uid: "c1", name: "kind", kind: "KubernetesCluster")])
    await waitUntil { !activations(messaging).isEmpty }
    #expect(activations(messaging).count == 1)
    #expect(shell.navigator.current.clusterId == "c1")
    frame.disconnect()
  }

  @Test func showsWhatMainSaysWhileItConnects() async {
    let messaging = Self.sidecar()
    let shell = Self.shell(open: "c1")
    let frame = ClusterFrameModel(defaults: Self.defaults())
    frame.attach(to: shell)
    frame.connect(messaging: messaging, proxy: nil)
    await waitUntil { !activations(messaging).isEmpty }

    messaging.push([["message": "Authenticating", "level": "info"]], on: "cluster:c1:connection-update")
    await waitUntil { frame.connectionOutput["c1"]?.count == 1 }
    #expect(!frame.hasErrorsOrWarnings("c1"))

    messaging.push([["message": "Unable to connect\n", "level": "error"]], on: "cluster:c1:connection-update")
    messaging.push([["level": "info"]], on: "cluster:c1:connection-update")
    await waitUntil { frame.connectionOutput["c1"]?.count == 2 }
    #expect(frame.hasErrorsOrWarnings("c1"))
    #expect(frame.connectionOutput["c1"]?.map(\.message) == ["Authenticating", "Unable to connect\n"])

    // The output goes away with the connection.
    messaging.push(["clusterId": "c1", "state": Self.ready], on: "cluster-state-sync")
    await waitUntil { frame.isReady("c1") }
    #expect(frame.connectionOutput["c1"] == nil)
    frame.disconnect()
  }

  @Test func reconnectingForcesTheConnectionAndForgetsTheOutput() async {
    let messaging = Self.sidecar()
    let shell = Self.shell(open: "c1")
    let frame = ClusterFrameModel(defaults: Self.defaults())
    frame.attach(to: shell)
    frame.connect(messaging: messaging, proxy: nil)
    await waitUntil { !activations(messaging).isEmpty }
    messaging.push([["message": "Unable to connect", "level": "error"]], on: "cluster:c1:connection-update")
    await waitUntil { frame.hasErrorsOrWarnings("c1") }

    await frame.reconnect("c1")
    #expect(activations(messaging).last == ["clusterId": "c1", "force": true])
    #expect(frame.connectionOutput["c1"]?.isEmpty == true)
    #expect(!frame.reconnecting.contains("c1"))
    frame.disconnect()
  }

  @Test func aFailedReconnectShowsTheErrorAsALine() async {
    let messaging = Self.sidecar()
    let shell = Self.shell(open: "c1")
    let frame = ClusterFrameModel(defaults: Self.defaults())
    frame.attach(to: shell)
    frame.connect(messaging: messaging, proxy: nil)
    await waitUntil { !activations(messaging).isEmpty }
    messaging.fail("activate-cluster")

    await frame.reconnect("c1")
    let output = frame.connectionOutput["c1"] ?? []
    #expect(output.count == 1)
    #expect(output.first?.level == .error)
    #expect(output.first?.message.contains("request failed") == true)
    #expect(frame.hasErrorsOrWarnings("c1"))
    #expect(!frame.reconnecting.contains("c1"))
    frame.disconnect()
  }

  @Test func theSidecarGoingAwayForgetsEverything() async {
    let messaging = Self.sidecar(states: [["clusterId": "c1", "state": Self.ready]])
    let frame = ClusterFrameModel(defaults: Self.defaults())
    frame.connect(messaging: messaging, proxy: nil)
    await waitUntil { frame.isReady("c1") }
    let generation = frame.connectionGeneration
    frame.disconnect()
    #expect(!frame.isReady("c1"))
    #expect(frame.records.isEmpty)
    #expect(frame.connectionGeneration > generation)
    #expect(frame.session(for: "c1") == nil)
  }

  @Test func theNameIsTheEntityThenTheRecord() async {
    let shell = Self.shell()
    let frame = ClusterFrameModel(defaults: Self.defaults())
    frame.attach(to: shell)
    #expect(frame.name(of: "c1") == "name-c1")
    #expect(frame.name(of: "zzz") == "zzz")
  }

  @Test func theStartPageComesFromTheStateOfTheCluster() async {
    let messaging = Self.sidecar(states: [["clusterId": "c1", "state": Self.ready]])
    let frame = ClusterFrameModel(defaults: Self.defaults())
    frame.connect(messaging: messaging, proxy: nil)
    await waitUntil { frame.isReady("c1") }
    #expect(frame.page(for: .cluster(id: "c1")) == "/overview")
    #expect(frame.page(for: .cluster(id: "c1", page: "/pods")) == "/pods")
    #expect(frame.page(for: .catalog()) == nil)
    frame.disconnect()
  }
}
