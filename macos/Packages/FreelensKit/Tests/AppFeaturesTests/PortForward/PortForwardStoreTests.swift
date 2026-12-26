/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation
import SidecarClient
import Testing

@testable import AppFeatures

@MainActor
@Suite struct ForwardedPortTests {
  @Test func hasTheIdAndTheSearchFieldsOfTheElectronItem() {
    let forward = PortForwardFixtures.forward("web", namespace: "shop", port: 80, forwardPort: 8080)
    #expect(forward.id == "shop-pod-web:80")
    #expect(forward.searchFields == ["web", "shop", "pod", "80", "8080", "Active"])
  }

  @Test func defaultsToActiveHttpOnLocalhost() {
    let forward = PortForwardFixtures.forward()
    #expect(forward.status == .active)
    #expect(forward.protocolName == "http")
    #expect(forward.address == "localhost")
  }

  @Test func theBrowserOpensTheFirstAddressWithTheProtocolAndTheLocalPort() {
    #expect(PortForwardFixtures.forward(forwardPort: 8080).browserAddress == "http://localhost:8080")
    let forward = PortForwardFixtures.forward(
      forwardPort: 9443, protocolName: "https", address: "127.0.0.1, ::1")
    #expect(forward.browserAddress == "https://127.0.0.1:9443")
  }

  @Test func predictsHttpsFromThePortNameOnly() {
    #expect(ForwardedPort.predictProtocol("https") == "https")
    #expect(ForwardedPort.predictProtocol("http") == "http")
    #expect(ForwardedPort.predictProtocol("web-https") == "http")
    #expect(ForwardedPort.predictProtocol(nil) == "http")
  }

  @Test func sameForwardMeansTheSameKindNameNamespaceAndPort() {
    let forward = PortForwardFixtures.forward(forwardPort: 1)
    #expect(forward.isSame(as: PortForwardFixtures.forward(forwardPort: 2, status: .disabled)))
    #expect(!forward.isSame(as: PortForwardFixtures.forward(port: 81)))
    #expect(!forward.isSame(as: PortForwardFixtures.forward(kind: "service")))
    #expect(!forward.isSame(as: PortForwardFixtures.forward(namespace: "other")))
  }

  @Test func readsAndWritesTheEntryTheElectronAppStores() throws {
    let json: JSONValue = [
      "kind": "service", "namespace": "shop", "name": "web", "port": 80, "forwardPort": 8080, "protocol": "https",
      "status": "Disabled", "address": "127.0.0.1",
    ]
    let forward = try #require(ForwardedPort(stored: json))
    #expect(
      forward
        == PortForwardFixtures.forward(
          "web", kind: "service", namespace: "shop", port: 80, forwardPort: 8080, status: .disabled,
          protocolName: "https", address: "127.0.0.1"))
    #expect(forward.stored == json)
  }

  @Test func readsAnOlderEntryWithoutStatusProtocolOrAddress() throws {
    let forward = try #require(
      ForwardedPort(
        stored: ["kind": "pod", "namespace": "default", "name": "web", "port": "8080", "forwardPort": 9090]))
    #expect(forward.status == .active)
    #expect(forward.protocolName == "http")
    #expect(forward.address == "localhost")
    #expect(forward.port == 8080)
    #expect(forward.forwardPort == 9090)
  }

  @Test func skipsAnEntryWithoutAKindANameOrAPort() {
    #expect(ForwardedPort(stored: ["kind": "pod", "name": "web"]) == nil)
    #expect(ForwardedPort(stored: ["name": "web", "port": 80]) == nil)
    #expect(ForwardedPort(stored: ["kind": "pod", "port": 80]) == nil)
    #expect(ForwardedPort(stored: "text") == nil)
  }
}

@MainActor
@Suite struct PortForwardStoreTests {
  typealias Rig = PortForwardFixtures.Rig

  @Test func addStartsAForwardOnAFreePortWhenTheLocalPortIsZero() async {
    let rig = Rig()
    let result = await rig.store.add(PortForwardFixtures.forward("web"))
    #expect(result.status == .active)
    #expect(result.forwardPort == 40000)
    #expect(rig.store.forwards == [result])
  }

  @Test func addKeepsTheLocalPortItWasGiven() async {
    let rig = Rig()
    let result = await rig.store.add(PortForwardFixtures.forward("web", forwardPort: 8080))
    #expect(result.forwardPort == 8080)
  }

  @Test func addReturnsAForwardThatExistsAsItIs() async {
    let rig = Rig()
    let first = await rig.store.add(PortForwardFixtures.forward("web", forwardPort: 8080))
    let second = await rig.store.add(PortForwardFixtures.forward("web", forwardPort: 9090))
    #expect(second == first)
    #expect(rig.store.forwards.count == 1)
    #expect(rig.backend.calls.filter { $0.hasPrefix("start") }.count == 1)
  }

  @Test func aForwardThatDoesNotStartStaysInTheListAsDisabled() async {
    let rig = Rig()
    rig.backend.fail("web")
    let result = await rig.store.add(PortForwardFixtures.forward("web", forwardPort: 8080))
    #expect(result.status == .disabled)
    #expect(rig.store.forwards.map(\.status) == [.disabled])
  }

  @Test func addDoesNotStartADisabledForward() async {
    let rig = Rig()
    let result = await rig.store.add(PortForwardFixtures.forward("web", status: .disabled))
    #expect(result.status == .disabled)
    #expect(rig.backend.calls.isEmpty)
  }

  @Test func stopMarksTheForwardDisabledAndTellsTheSidecar() async throws {
    let rig = Rig()
    let forward = await rig.store.add(PortForwardFixtures.forward("web"))
    try await rig.store.stop(forward)
    #expect(rig.store.find(forward)?.status == .disabled)
    #expect(!rig.backend.isRunning("web"))
  }

  @Test func aStopThatFailsThrowsAndLeavesTheStatus() async {
    let rig = Rig()
    let forward = await rig.store.add(PortForwardFixtures.forward("web"))
    rig.backend.failStopping("web")
    await #expect(throws: (any Error).self) { try await rig.store.stop(forward) }
    #expect(rig.store.find(forward)?.status == .active)
  }

  @Test func startRunsAStoppedForwardAgainOnItsLocalPort() async throws {
    let rig = Rig()
    let forward = await rig.store.add(PortForwardFixtures.forward("web", forwardPort: 8080))
    try await rig.store.stop(forward)
    let again = try await rig.store.start(forward)
    #expect(again.status == .active)
    #expect(again.forwardPort == 8080)
  }

  @Test func startOfAForwardNotInTheListThrows() async {
    let rig = Rig()
    await #expect(throws: PortForwardError.self) { try await rig.store.start(PortForwardFixtures.forward("web")) }
  }

  @Test func modifyOfARunningForwardStopsItAndStartsItWithTheNewValues() async throws {
    let rig = Rig()
    let forward = await rig.store.add(PortForwardFixtures.forward("web", forwardPort: 8080))
    var changed = forward
    changed.protocolName = "https"
    changed.address = "127.0.0.1"
    let result = try await rig.store.modify(changed, desiredPort: 9090)
    #expect(result.status == .active)
    #expect(result.forwardPort == 9090)
    #expect(result.protocolName == "https")
    #expect(result.address == "127.0.0.1")
    #expect(
      rig.backend.calls == [
        "start web:8080 on 8080 at localhost", "stop web:8080", "start web:8080 on 9090 at 127.0.0.1",
      ])
  }

  @Test func modifyAsksToStartAgainEvenWhenTheStopFails() async throws {
    let rig = Rig()
    let forward = await rig.store.add(PortForwardFixtures.forward("web", forwardPort: 8080))
    rig.backend.failStopping("web")
    let result = try await rig.store.modify(forward, desiredPort: 9090)
    // The sidecar still runs the forward, so it answers with the port it has.
    #expect(result.status == .active)
    #expect(result.forwardPort == 8080)
  }

  @Test func modifyOfAStoppedForwardOnlyChangesItsValues() async throws {
    let rig = Rig()
    let forward = await rig.store.add(PortForwardFixtures.forward("web", forwardPort: 8080, status: .disabled))
    let result = try await rig.store.modify(forward, desiredPort: 9090)
    #expect(result.status == .disabled)
    #expect(result.forwardPort == 9090)
    #expect(rig.backend.calls.isEmpty)
  }

  @Test func modifyReportsAForwardThatNoLongerStarts() async throws {
    let rig = Rig()
    let forward = await rig.store.add(PortForwardFixtures.forward("web", forwardPort: 8080))
    rig.backend.fail("web")
    let result = try await rig.store.modify(forward, desiredPort: 9090)
    #expect(result.status == .disabled)
  }

  @Test func modifyOfAForwardNotInTheListThrows() async {
    let rig = Rig()
    await #expect(throws: PortForwardError.self) {
      try await rig.store.modify(PortForwardFixtures.forward("web"), desiredPort: 1)
    }
  }

  @Test func removeStopsTheForwardAndTakesItOffTheList() async {
    let rig = Rig()
    let forward = await rig.store.add(PortForwardFixtures.forward("web"))
    let removal = await rig.store.remove(forward)
    #expect(removal == PortForwardStore.Removal(stopFailed: false))
    #expect(rig.store.forwards.isEmpty)
    #expect(!rig.backend.isRunning("web"))
  }

  @Test func removeTakesTheForwardOffTheListAlsoWhenTheStopFailsAndSaysSo() async {
    let rig = Rig()
    let forward = await rig.store.add(PortForwardFixtures.forward("web"))
    rig.backend.failStopping("web")
    let removal = await rig.store.remove(forward)
    #expect(removal.stopFailed)
    #expect(rig.store.forwards.isEmpty)
  }

  @Test func aStoppedForwardThatFailsToStopIsRemovedWithoutAWarning() async {
    let rig = Rig()
    let forward = await rig.store.add(PortForwardFixtures.forward("web", status: .disabled))
    rig.backend.failStopping("web")
    #expect(await rig.store.remove(forward) == PortForwardStore.Removal(stopFailed: false))
  }

  @Test func removeOfAnUnknownForwardDoesNothing() async {
    let rig = Rig()
    #expect(await rig.store.remove(PortForwardFixtures.forward("web")) == PortForwardStore.Removal())
  }

  @Test func removeAllRemovesEveryForward() async {
    let rig = Rig()
    let first = await rig.store.add(PortForwardFixtures.forward("a"))
    let second = await rig.store.add(PortForwardFixtures.forward("b"))
    let removals = await rig.store.removeAll([first, second])
    #expect(removals.count == 2)
    #expect(rig.store.forwards.isEmpty)
  }

  @Test func currentStateAsksTheSidecarForTheLocalPort() async throws {
    let rig = Rig()
    let forward = await rig.store.add(PortForwardFixtures.forward("web", forwardPort: 8080))
    let running = try await rig.store.currentState(of: forward)
    #expect(running?.status == .active)
    #expect(running?.forwardPort == 8080)
    try await rig.store.stop(forward)
    let stopped = try await rig.store.currentState(of: forward)
    #expect(stopped?.status == .disabled)
    #expect(stopped?.forwardPort == 0)
  }

  @Test func currentStateIsNilWhenTheSidecarDoesNotAnswerAndThrowsForAnUnknownForward() async throws {
    let rig = Rig()
    let forward = await rig.store.add(PortForwardFixtures.forward("web"))
    rig.backend.setUnreachable(true)
    #expect(try await rig.store.currentState(of: forward) == nil)
    await #expect(throws: PortForwardError.self) {
      try await rig.store.currentState(of: PortForwardFixtures.forward("other"))
    }
  }

  // MARK: Saved forwards

  @Test func savesTheListAfterEveryChange() async {
    let rig = Rig()
    let forward = await rig.store.add(PortForwardFixtures.forward("web", forwardPort: 8080))
    await rig.store.flush()
    #expect(await rig.persistence.load() == [forward])
    await rig.store.remove(forward)
    await rig.store.flush()
    #expect(await rig.persistence.load() == [])
  }

  @Test func loadStartsTheSavedForwardsAndAddsTheDisabledOnesWithoutStartingThem() async {
    let rig = Rig(saved: [
      PortForwardFixtures.forward("off", forwardPort: 7000, status: .disabled),
      PortForwardFixtures.forward("on", forwardPort: 8000, status: .active),
    ])
    await rig.store.load()
    #expect(rig.store.isReady)
    #expect(rig.store.forwards.map(\.name) == ["off", "on"])
    #expect(rig.store.find(PortForwardFixtures.forward("off"))?.status == .disabled)
    #expect(rig.store.find(PortForwardFixtures.forward("on"))?.status == .active)
    #expect(rig.backend.calls == ["start on:8080 on 8000 at localhost"])
    #expect(rig.errors.isEmpty)
  }

  @Test func loadSaysSoWhenASavedForwardDoesNotStart() async {
    let rig = Rig(saved: [PortForwardFixtures.forward("on", forwardPort: 8000)])
    rig.backend.fail("on")
    await rig.store.load()
    #expect(rig.errors == ["One or more port-forwards could not be started"])
    #expect(rig.store.forwards.map(\.status) == [.disabled])
  }

  @Test func aSavedForwardThatDoesNotStartAtLaunchStaysActiveInTheSavedList() async {
    let rig = Rig(saved: [PortForwardFixtures.forward("on", forwardPort: 8000)])
    rig.backend.fail("on")
    await rig.store.load()
    await rig.store.flush()
    #expect(rig.store.forwards.map(\.status) == [.disabled])
    #expect(await rig.persistence.load()?.map(\.status) == [.active])
    // Once the user stops it, the saved state follows.
    try? await rig.store.stop(PortForwardFixtures.forward("on"))
    await rig.store.flush()
    #expect(await rig.persistence.load()?.map(\.status) == [.disabled])
  }

  @Test func loadRunsOnce() async {
    let rig = Rig(saved: [PortForwardFixtures.forward("on", forwardPort: 8000)])
    await rig.store.load()
    await rig.store.load()
    #expect(rig.backend.calls.filter { $0.hasPrefix("start") }.count == 1)
  }

  @Test func withNothingSavedTheStoreIsReadyAndEmpty() async {
    let rig = Rig()
    await rig.store.load()
    #expect(rig.store.isReady)
    #expect(rig.store.forwards.isEmpty)
  }
}

@MainActor
@Suite struct FrameStoragePersistenceTests {
  static let saved: JSONValue = [
    "kind": "pod", "namespace": "default", "name": "web", "port": 80, "forwardPort": 8080, "protocol": "http",
    "status": "Active", "address": "localhost",
  ]

  @Test func readsTheForwardsOfTheClusterStorage() async throws {
    let storage = FakeFrameStorage(["port_forwards": [Self.saved], "dock": "x"])
    let persistence = FrameStoragePersistence(clusterId: "c1", messaging: storage)
    let forwards = try #require(await persistence.load())
    #expect(forwards.map(\.name) == ["web"])
    let request = try #require(storage.requests.withLock { $0.first })
    #expect(request.channel == "read-frame-local-storage")
    #expect(request.payload == ["type": "cluster", "clusterId": "c1"])
  }

  @Test func nothingSavedIsNil() async {
    let persistence = FrameStoragePersistence(clusterId: "c1", messaging: FakeFrameStorage([:]))
    #expect(await persistence.load() == nil)
  }

  @Test func savesTheForwardsAndKeepsTheOtherEntriesOfTheFile() async throws {
    let storage = FakeFrameStorage(["dock": ["tabs": []], "port_forwards": []])
    let persistence = FrameStoragePersistence(clusterId: "c1", messaging: storage)
    await persistence.save([PortForwardFixtures.forward("web", port: 80, forwardPort: 8080)])
    let write = try #require(storage.writes.first)
    #expect(write["storage"] == ["type": "cluster", "clusterId": "c1"])
    #expect(storage.current?["dock"] == ["tabs": []])
    #expect(storage.current?["port_forwards"] == [Self.saved])
  }

  @Test func doesNotWriteOverAFileItCannotRead() async {
    let storage = FakeFrameStorage(nil)
    let persistence = FrameStoragePersistence(clusterId: "c1", messaging: storage)
    await persistence.save([PortForwardFixtures.forward("web")])
    #expect(storage.writes.isEmpty)
    #expect(await persistence.load() == nil)
  }
}
