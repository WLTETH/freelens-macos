/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation
import Synchronization
import Testing

@testable import KubeKit

@Suite struct WatchReconnectTests {
  /// A sleep that takes a few milliseconds whatever it is asked for.
  static func quick() -> @Sendable (Duration) async throws -> Void {
    { _ in try await Task.sleep(for: .milliseconds(20)) }
  }

  /// A sleep that waits for a probe timer or a backoff of a second or more, forever.
  static let stuckOnLongWaits: @Sendable (Duration) async throws -> Void = { duration in
    try await Task.sleep(for: duration >= .seconds(1) ? .seconds(600) : .milliseconds(1))
  }

  @Test func backsOffFromFiveSecondsUpToAMinute() {
    #expect(watchBackoff(failures: 1) == .zero)
    #expect(watchBackoff(failures: 2) == .seconds(5))
    #expect(watchBackoff(failures: 3) == .seconds(10))
    #expect(watchBackoff(failures: 6) == .seconds(60))
    #expect(watchBackoff(failures: 500) == .seconds(60))
  }

  @Test func probesEveryTwoSecondsUpToTen() {
    #expect(probeDelay(attempt: 0) == .seconds(2))
    #expect(probeDelay(attempt: 1) == .seconds(4))
    #expect(probeDelay(attempt: 3) == .seconds(10))
    #expect(probeDelay(attempt: 100) == .seconds(10))
  }

  @Test func theFallbackWaitsAFlatFiveSeconds() async throws {
    let asked = Mutex<[Duration]>([])
    let reconnect = BackoffWatchReconnect(sleep: { duration in asked.withLock { $0.append(duration) } })

    for failures in [1, 2, 5, 50] { try await reconnect.wait(failures: failures) }

    #expect(asked.withLock { $0 } == Array(repeating: .seconds(5), count: 4))
  }

  @Test func oneProbeServesAllWaitingWatches() async throws {
    let probes = Mutex(0)
    let reconnect = SharedWatchReconnect(
      probe: {
        let count = probes.withLock { value -> Int in
          value += 1
          return value
        }
        try await Task.sleep(for: .milliseconds(30))
        return count >= 3
      },
      sleep: Self.quick(), random: { 0.5 })

    try await withThrowingTaskGroup(of: Void.self) { group in
      for _ in 0..<50 { group.addTask { try await reconnect.wait(failures: 1) } }
      try await group.waitForAll()
    }

    // Two probes found no answer, the third did, for fifty waiting watches.
    #expect(probes.withLock { $0 } == 3)
    #expect(await reconnect.isClusterUnreachable == false)
  }

  @Test func theFirstProbeWaitsForItsTimer() async throws {
    let probes = Mutex(0)
    let reconnect = SharedWatchReconnect(
      probe: {
        probes.withLock { $0 += 1 }
        return true
      },
      sleep: Self.stuckOnLongWaits, random: { 0 })

    let waiting = Task { try await reconnect.wait(failures: 1) }
    try await Task.sleep(for: .milliseconds(100))

    #expect(probes.withLock { $0 } == 0)
    waiting.cancel()
  }

  @Test func aConnectedWatchReleasesTheWaitingOnes() async throws {
    let reconnect = SharedWatchReconnect(probe: { false }, sleep: Self.stuckOnLongWaits, random: { 0 })
    let released = Mutex(0)

    let waiters = (0..<5).map { _ in
      Task {
        try await reconnect.wait(failures: 1)
        released.withLock { $0 += 1 }
      }
    }
    try await Task.sleep(for: .milliseconds(100))
    #expect(released.withLock { $0 } == 0)

    await reconnect.connected()
    for waiter in waiters { try await waiter.value }

    #expect(released.withLock { $0 } == 5)
  }

  @Test func wakeProbesAtOnce() async throws {
    let reconnect = SharedWatchReconnect(probe: { true }, sleep: Self.stuckOnLongWaits, random: { 0 })

    let waiter = Task { try await reconnect.wait(failures: 1) }
    try await Task.sleep(for: .milliseconds(50))
    await reconnect.wake()

    try await waiter.value
  }

  @Test func aTimerThatFiresDuringAProbeStartsNoSecondProbe() async throws {
    let probes = Mutex(0)
    let reconnect = SharedWatchReconnect(
      probe: {
        probes.withLock { $0 += 1 }
        try await Task.sleep(for: .seconds(600))
        return true
      },
      sleep: Self.stuckOnLongWaits, random: { 0 })

    let waiter = Task { try await reconnect.wait(failures: 1) }
    try await Task.sleep(for: .milliseconds(50))
    // The wake() that comes after the sleep of the timer ended and before its call arrives.
    await reconnect.wake()
    #expect(await eventually { probes.withLock { $0 } == 1 })

    await reconnect.probeTimerFired()
    try await Task.sleep(for: .milliseconds(50))
    #expect(probes.withLock { $0 } == 1)

    waiter.cancel()
    await #expect(throws: CancellationError.self) { try await waiter.value }
  }

  @Test func marksTheClusterUnreachableWhileProbesFail() async throws {
    let reconnect = SharedWatchReconnect(probe: { false }, sleep: Self.quick(), random: { 0 })

    let waiting = Task { try await reconnect.wait(failures: 1) }
    #expect(await eventually { await reconnect.isClusterUnreachable })

    waiting.cancel()
    await #expect(throws: CancellationError.self) { try await waiting.value }
  }

  @Test func aWatchInItsOwnBackoffWaitsForTheCluster() async throws {
    let asked = Mutex<[Duration]>([])
    let reconnect = SharedWatchReconnect(
      probe: { true },
      sleep: { duration in
        asked.withLock { $0.append(duration) }
        try await Task.sleep(for: .milliseconds(5))
      },
      random: { 0.5 })

    try await reconnect.wait(failures: 2)

    // 5 s backoff less jitter (0.875), then the probe timer, then the release spread.
    #expect(asked.withLock { $0 }.first == .milliseconds(4_375))
    #expect(asked.withLock { $0 }.count == 3)
  }

  @Test func reportsEveryChangeOfTheReachability() async throws {
    let answers = Mutex(false)
    let changes = Mutex<[Bool]>([])
    let reconnect = SharedWatchReconnect(
      probe: { answers.withLock { $0 } }, sleep: Self.quick(), random: { 0 },
      onUnreachableChange: { value in changes.withLock { $0.append(value) } })

    let waiting = Task { try await reconnect.wait(failures: 1) }
    #expect(await eventually { changes.withLock { $0 } == [true] })

    // Further failed probes change nothing; the answer that releases the watch does.
    try await Task.sleep(for: .milliseconds(100))
    answers.withLock { $0 = true }
    try await waiting.value
    #expect(changes.withLock { $0 } == [true, false])
  }

  @Test func probesTheVersionOfTheCluster() async throws {
    func reachable(_ send: @escaping StubTransport.Send) async -> (Bool, [String]) {
      let transport = StubTransport(send: send)
      let answered = await KubeClient(transport: transport).isReachable()
      return (answered, transport.requests.map(\.path))
    }

    let (forbidden, paths) = await reachable { _ in KubeResponse(status: 403, body: Data()) }
    #expect(forbidden)
    #expect(paths == ["/api-kube/version"])
    #expect(await reachable { _ in KubeResponse(status: 200, body: Data()) }.0)
    #expect(await !reachable { _ in KubeResponse(status: 500, body: Data()) }.0)
    #expect(await !reachable { _ in throw URLError(.cannotConnectToHost) }.0)
  }

  @Test func countsAProbeWithoutAnAnswerAsNone() async {
    let transport = StubTransport(send: { _ in
      try await Task.sleep(for: .seconds(600))
      return KubeResponse(status: 200, body: Data())
    })
    #expect(await !KubeClient(transport: transport).isReachable(timeout: .milliseconds(50)))
  }
}
