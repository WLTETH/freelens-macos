/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation
import SidecarClient
import Synchronization
import Testing

@testable import AppFeatures

/// A sidecar that answers requests from a table, records the messages the app sends, and lets
/// the test push messages on any channel.
final class FakeMessaging: ShellMessaging {
  struct State {
    var answers: [String: JSONValue] = [:]
    var sent: [(channel: String, payload: JSONValue)] = []
    var streams: [String: AsyncThrowingStream<JSONValue, Error>.Continuation] = [:]
    var counts: [String: StreamCount] = [:]
    var beforeAnswer: (@Sendable () -> Void)?
    var requests: [(channel: String, payload: JSONValue)] = []
    var failing: Set<String> = []
  }

  struct RequestFailed: Error, CustomStringConvertible {
    let description: String
  }

  /// How many messages were pushed into a stream, and how many times its reader asked for the
  /// next one. A reader that asks again has finished the message it had.
  struct StreamCount {
    var pushed = 0
    var pulls = 0
  }

  let state = Mutex(State())

  func answer(_ channel: String, with value: JSONValue) {
    state.withLock { $0.answers[channel] = value }
  }

  func push(_ payload: JSONValue, on channel: String) {
    let continuation = state.withLock { state in
      state.counts[channel, default: StreamCount()].pushed += 1
      return state.streams[channel]
    }
    _ = continuation?.yield(payload)
  }

  /// Whether the readers have taken every pushed message and are waiting for the next one.
  var hasDeliveredEverything: Bool {
    state.withLock { $0.counts.values.allSatisfy { $0.pushed == 0 || $0.pulls > $0.pushed } }
  }

  var sent: [(channel: String, payload: JSONValue)] {
    state.withLock { $0.sent }
  }

  /// The requests the app made, in order.
  var requests: [(channel: String, payload: JSONValue)] {
    state.withLock { $0.requests }
  }

  /// Makes the requests on `channel` fail.
  func fail(_ channel: String) {
    state.withLock { _ = $0.failing.insert(channel) }
  }

  func request(_ channel: String, payload: JSONValue) async throws -> JSONValue {
    let (before, answer, fails) = state.withLock { state in
      state.requests.append((channel, payload))
      return (
        state.beforeAnswer, state.answers["\(channel) \(payload.stringValue ?? "")"], state.failing.contains(channel)
      )
    }
    if fails { throw RequestFailed(description: "request failed: \(channel)") }
    if let before {
      before()
      // Let the messages pushed before the answer arrive first: wait until each reader has taken
      // what was pushed and asked for more. A reader that never started would wait forever, so the
      // wait ends after a minute.
      let deadline = ContinuousClock.now + .seconds(60)
      while !hasDeliveredEverything, ContinuousClock.now < deadline {
        await Task.yield()
      }
    }
    return answer ?? ["callWasSuccessful": false, "error": "no answer"]
  }

  func send(message channel: String, payload: JSONValue) async throws {
    state.withLock { $0.sent.append((channel, payload)) }
  }

  func messages(on channel: String) async throws -> AsyncThrowingStream<JSONValue, Error> {
    let (inner, continuation) = AsyncThrowingStream<JSONValue, Error>.makeStream()
    state.withLock {
      $0.streams[channel] = continuation
      $0.counts[channel] = StreamCount()
    }
    let reader = Reader(inner.makeAsyncIterator())
    return AsyncThrowingStream {
      // Counted when the reader asks, before it waits: a reader that asks again is done with the
      // message it had before.
      self.state.withLock { $0.counts[channel, default: StreamCount()].pulls += 1 }
      return try await reader.next()
    }
  }
}

/// The iterator of a stream, which one reader uses.
private final class Reader: @unchecked Sendable {
  private var iterator: AsyncThrowingStream<JSONValue, Error>.AsyncIterator

  init(_ iterator: AsyncThrowingStream<JSONValue, Error>.AsyncIterator) { self.iterator = iterator }

  func next() async throws -> JSONValue? { try await iterator.next() }
}

/// Waits for `condition`. The limit is long, because a loaded machine runs tasks late; a test that waits for nothing never reaches it.
@MainActor
func waitUntil(_ condition: @MainActor () -> Bool) async {
  let deadline = ContinuousClock.now + .seconds(60)
  while !condition(), ContinuousClock.now < deadline {
    try? await Task.sleep(for: .milliseconds(5))
  }
}

/// Collects what a sync applies.
@MainActor
final class Applied {
  var models: [JSONValue] = []
}

@MainActor
@Suite struct CoreStoreSyncTests {
  let messaging = FakeMessaging()
  let applied = Applied()

  func makeSync() -> CoreStoreSync {
    CoreStoreSync(configName: "lens-hotbar-store", messaging: messaging) { [applied] in applied.models.append($0) }
  }

  @Test func appliesTheAnswer() async throws {
    messaging.answer(
      "core-persistent-storage-state lens-hotbar-store", with: ["callWasSuccessful": true, "response": ["v": 1]])
    try await makeSync().start()
    #expect(applied.models == [["v": 1]])
  }

  @Test func aChangeBeforeTheAnswerWins() async throws {
    messaging.answer(
      "core-persistent-storage-state lens-hotbar-store", with: ["callWasSuccessful": true, "response": ["v": 1]])
    let messaging = self.messaging
    messaging.state.withLock {
      $0.beforeAnswer = { messaging.push(["v": 2], on: "store-sync-renderer:core:lens-hotbar-store") }
    }
    try await makeSync().start()
    #expect(applied.models == [["v": 2]])
  }

  @Test func throwsWhenMainRefuses() async {
    messaging.answer(
      "core-persistent-storage-state lens-hotbar-store", with: ["callWasSuccessful": false, "error": "unknown store"])
    await #expect(throws: CoreStoreSync.SyncError.refused(configName: "lens-hotbar-store", reason: "unknown store")) {
      try await makeSync().start()
    }
  }

  @Test func sendsOnlyAfterTheLoadAndNeverEchoes() async throws {
    messaging.answer(
      "core-persistent-storage-state lens-hotbar-store", with: ["callWasSuccessful": true, "response": ["v": 1]])
    let sync = makeSync()
    try await sync.send(["v": 0])
    #expect(messaging.sent.isEmpty)

    try await sync.start()
    try await sync.send(["v": 1])
    #expect(messaging.sent.isEmpty)

    try await sync.send(["v": 3])
    try await sync.send(["v": 3])
    #expect(messaging.sent.count == 1)
    #expect(messaging.sent.first?.channel == "store-sync-main:core:lens-hotbar-store")
    #expect(messaging.sent.first?.payload == ["v": 3])
  }

  @Test func aChangeBackToTheLoadedStateStillReachesMain() async throws {
    messaging.answer(
      "core-persistent-storage-state lens-hotbar-store", with: ["callWasSuccessful": true, "response": ["v": 1]])
    let sync = makeSync()
    try await sync.start()
    try await sync.send(["v": 2])
    try await sync.send(["v": 1])
    #expect(messaging.sent.map(\.payload) == [["v": 2], ["v": 1]])
  }

  @Test func followsTheChangesOfMain() async throws {
    messaging.answer(
      "core-persistent-storage-state lens-hotbar-store", with: ["callWasSuccessful": true, "response": ["v": 1]])
    let sync = makeSync()
    try await sync.start()
    messaging.push(["v": 5], on: "store-sync-renderer:core:lens-hotbar-store")
    await waitUntil { applied.models.count >= 2 }
    #expect(applied.models == [["v": 1], ["v": 5]])
    await sync.stop()
  }
}

@MainActor
@Suite struct ShellModelTests {
  static let welcome = CatalogEntitySummary(
    uid: "welcome-page-entity", name: "Welcome Page", source: "app", kind: "General", path: "/welcome")
  static let catalog = CatalogEntitySummary(
    uid: "catalog-entity", name: "Catalog", source: "app", kind: "General", path: "/catalog")
  static let cluster = CatalogEntitySummary(uid: "c1", name: "kind-kind", source: "local", kind: "KubernetesCluster")

  func makeModel() -> ShellModel {
    let model = ShellModel()
    model.setEntities([Self.welcome, Self.catalog, Self.cluster])
    model.setHotbarStore(HotbarStoreModel(hotbars: [Hotbar(id: "h1", name: "Default")], activeHotbarId: "h1"))
    return model
  }

  @Test func runningAnEntityOpensItsPage() {
    let model = makeModel()
    model.run(Self.cluster)
    #expect(model.navigator.current == .cluster(id: "c1"))
    model.run(Self.catalog)
    #expect(model.navigator.current == .catalog())
  }

  @Test func runningALinkOpensTheBrowser() {
    let model = makeModel()
    var opened: URL?
    model.openURL = { opened = $0 }
    model.run(CatalogEntitySummary(uid: "l", name: "Docs", kind: "WebLink", url: "https://freelens.app"))
    #expect(opened == URL(string: "https://freelens.app"))
    #expect(model.navigator.current == .welcome)
  }

  @Test func theActiveEntityFollowsThePageAndStaysOnOtherPages() {
    let model = makeModel()
    model.updateActiveEntity()
    #expect(model.activeEntityId == "welcome-page-entity")
    model.navigator.navigate(to: .catalog(group: "g", kind: "K"))
    model.updateActiveEntity()
    #expect(model.activeEntityId == "catalog-entity")
    model.navigator.navigate(to: .preferences())
    model.updateActiveEntity()
    #expect(model.activeEntityId == "catalog-entity")
    model.navigator.navigate(to: .cluster(id: "c1", page: "/pods"))
    model.updateActiveEntity()
    #expect(model.activeEntityId == "c1")
  }

  @Test(arguments: [ShellRoute.preferences(), .addCluster, .entitySettings(entityId: "c1"), .terminal])
  func leavingAClusterClearsTheActiveEntity(next: ShellRoute) {
    let model = makeModel()
    model.navigator.navigate(to: .cluster(id: "c1"))
    model.updateActiveEntity()
    model.navigator.navigate(to: next)
    model.updateActiveEntity()
    #expect(model.activeEntityId == nil)
    model.navigator.navigate(to: .catalog())
    model.updateActiveEntity()
    #expect(model.activeEntityId == "catalog-entity")
  }

  @Test func theMenuTogglesTheHotbar() {
    let model = makeModel()
    let add = model.menuItems(for: Self.cluster)[0]
    #expect(add.title == "Add to Hotbar")
    add.action()
    #expect(model.isInActiveHotbar("c1"))
    let remove = model.menuItems(for: Self.cluster)[0]
    #expect(remove.title == "Remove from Hotbar")
    remove.action()
    #expect(!model.isInActiveHotbar("c1"))
  }

  @Test func aFullHotbarShowsAnError() {
    let model = makeModel()
    for index in 0..<defaultHotbarCells {
      model.addToActiveHotbar(CatalogEntitySummary(uid: "e\(index)", name: "e\(index)", kind: "General"))
    }
    #expect(model.notifications.notifications.isEmpty)
    model.addToActiveHotbar(Self.cluster)
    #expect(model.notifications.notifications.count == 1)
    #expect(model.notifications.notifications.first?.status == .error)
  }

  @Test func loadsTheUserStoreWhenTheHotbarStoreFails() async {
    let messaging = FakeMessaging()
    messaging.answer(
      "core-persistent-storage-state lens-hotbar-store",
      with: ["callWasSuccessful": false, "error": "no such store"])
    messaging.answer(
      "core-persistent-storage-state lens-user-store",
      with: ["callWasSuccessful": true, "response": ["preferences": ["hotbarAutoHide": true]]])

    let model = ShellModel()
    await model.connect(to: messaging)
    #expect(model.hotbarAutoHide)
    model.disconnect()
  }

  @Test func connectsToTheSidecar() async throws {
    let messaging = FakeMessaging()
    messaging.answer(
      "core-persistent-storage-state lens-hotbar-store",
      with: [
        "callWasSuccessful": true,
        "response": [
          "hotbars": [["id": "h1", "name": "Default", "items": [["entity": ["uid": "c1", "name": "kind-kind"]], nil]]],
          "activeHotbarId": "h1",
        ],
      ])
    messaging.answer(
      "core-persistent-storage-state lens-user-store",
      with: ["callWasSuccessful": true, "response": ["preferences": ["hotbarAutoHide": true]]])

    let model = ShellModel()
    await model.connect(to: messaging)
    #expect(model.activeHotbar?.items.first??.entity.uid == "c1")
    #expect(model.hotbarAutoHide)

    messaging.push(CatalogAndAvatarFixtures.mainCatalog, on: "catalog-entities")
    await waitUntil { !model.entities.isEmpty }
    #expect(model.entities["c1"]?.isConnected == true)
    #expect(model.orderedEntities.map(\.uid) == ["welcome-page-entity", "c1", "a0b1"])

    model.removeFromActiveHotbar("c1")
    await waitUntil { messaging.sent.contains { $0.channel == "store-sync-main:core:lens-hotbar-store" } }
    let sent = try #require(messaging.sent.last { $0.channel == "store-sync-main:core:lens-hotbar-store" })
    guard case .array(let hotbars) = sent.payload["hotbars"] else {
      Issue.record("The hotbars are not an array")
      return
    }
    #expect(hotbars.first?["items"] == .array([.null, .null]))
    model.disconnect()
  }
}

enum CatalogAndAvatarFixtures {
  static let cluster = CatalogEntitySummaryTests.cluster

  /// An event of `catalog-entities` as the sidecar sends it: the entities of main, serialized by
  /// their `toJSON()`, in the order of main.
  static let mainCatalog: JSONValue = [
    [
      "apiVersion": "entity.k8slens.dev/v1alpha1", "kind": "General",
      "metadata": ["uid": "welcome-page-entity", "name": "Welcome Page", "source": "app", "labels": [:]],
      "spec": ["path": "/welcome", "icon": ["material": "meeting_room", "background": "#3d90ce"]],
      "status": ["phase": "active"],
    ],
    [
      "apiVersion": "entity.k8slens.dev/v1alpha1", "kind": "KubernetesCluster",
      "metadata": [
        "uid": "c1", "name": "kind-kind", "source": "local", "labels": ["file": "/Users/me/.kube/config"],
        "distro": "kind", "kubeVersion": "v1.31.0", "lastSeen": "2026-12-12T10:00:00.000Z",
      ],
      "spec": ["kubeconfigPath": "/k", "kubeconfigContext": "kind", "metrics": ["source": "local"]],
      "status": ["phase": "connected", "reason": "", "message": "", "active": true],
    ],
    [
      "apiVersion": "entity.k8slens.dev/v1alpha1", "kind": "WebLink",
      "metadata": ["uid": "a0b1", "name": "Docs", "source": "local", "labels": [:]],
      "spec": ["url": "https://freelens.app"],
      "status": ["phase": "available", "active": true],
    ],
  ]
}

@MainActor
@Suite struct ShellConnectionTests {
  static func sidecar(hotbar: String) -> FakeMessaging {
    let messaging = FakeMessaging()
    messaging.answer(
      "core-persistent-storage-state lens-hotbar-store",
      with: [
        "callWasSuccessful": true,
        "response": ["hotbars": [["id": .string(hotbar), "name": "Default", "items": [nil]]], "activeHotbarId": .string(hotbar)],
      ])
    messaging.answer(
      "core-persistent-storage-state lens-user-store", with: ["callWasSuccessful": true, "response": [:]])
    return messaging
  }

  @Test func connectsAgainAfterTheSidecarRestarts() async {
    let model = ShellModel()
    let (events, continuation) = AsyncStream<ShellConnectionEvent>.makeStream()
    let following = Task { await model.follow(events) }

    continuation.yield(.connected(Self.sidecar(hotbar: "first")))
    await waitUntil { model.hotbarStore.activeHotbarId == "first" }
    #expect(model.hotbarStore.activeHotbarId == "first")

    continuation.yield(.disconnected)
    let second = Self.sidecar(hotbar: "second")
    continuation.yield(.connected(second))
    await waitUntil { model.hotbarStore.activeHotbarId == "second" }
    #expect(model.hotbarStore.activeHotbarId == "second")

    model.addToActiveHotbar(CatalogEntitySummary(uid: "c1", name: "kind", kind: "KubernetesCluster"))
    await waitUntil { second.sent.contains { $0.channel == "store-sync-main:core:lens-hotbar-store" } }
    #expect(second.sent.contains { $0.channel == "store-sync-main:core:lens-hotbar-store" })

    continuation.finish()
    await following.value
    model.disconnect()
  }
}
