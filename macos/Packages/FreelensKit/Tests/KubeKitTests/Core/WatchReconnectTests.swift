
import Foundation
import Synchronization
import Testing

@testable import KubeKit

@Suite struct WatchReconnectTests {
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

  @Test func oneProbeServesAllWaitingWatches() async throws {
    let probes = Mutex(0)
    let reconnect = SharedWatchReconnect(
      probe: {
        let count = probes.withLock { value -> Int in
          value += 1
          return value
        }
        try await Task.sleep(for: .milliseconds(30))
        return count >= 2
      },
      sleep: { _ in try await Task.sleep(for: .milliseconds(1)) },
      random: { 0.5 })

    try await withThrowingTaskGroup(of: Void.self) { group in
      for _ in 0..<10 { group.addTask { try await reconnect.wait(failures: 1) } }
      try await group.waitForAll()
    }

    // The first probe finds no answer, the second does; ten watches share them.
    #expect(probes.withLock { $0 } <= 3)
    #expect(await reconnect.isClusterUnreachable == false)
  }

  @Test func marksTheClusterUnreachableWhileProbesFail() async throws {
    let reconnect = SharedWatchReconnect(
      probe: { false }, sleep: { _ in try await Task.sleep(for: .milliseconds(1)) }, random: { 0 })

    let waiting = Task { try await reconnect.wait(failures: 1) }
    #expect(await eventually { await reconnect.isClusterUnreachable })

    waiting.cancel()
    await #expect(throws: CancellationError.self) { try await waiting.value }
  }
}
