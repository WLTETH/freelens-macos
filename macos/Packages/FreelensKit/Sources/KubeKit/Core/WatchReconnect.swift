/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation

/// Decides when a failed watch starts again: quickly once the cluster answers, without
/// every watch asking it on its own while it does not. Mirrors `createWatchReconnect`
/// of the renderer.
public protocol WatchReconnect: Sendable {
  /// Returns when the watch may start again. `failures` counts the failures in a row
  /// since the watch last connected. Throws `CancellationError` when the task is cancelled.
  func wait(failures: Int) async throws
  /// A watch connected: the cluster answers.
  func connected() async
}

/// The own wait of a watch that failed `failures` times in a row: none for the first, then
/// 5 seconds doubling up to a minute.
public func watchBackoff(failures: Int) -> Duration {
  failures <= 1 ? .zero : .milliseconds(min(60_000, 5_000 * (1 << min(failures - 2, 10))))
}

/// The wait before the probe that follows `attempt` failed probes.
public func probeDelay(attempt: Int) -> Duration {
  .milliseconds(min(10_000, 2_000 * (1 << min(attempt, 10))))
}

/// A watch that waits its own backoff only.
public struct BackoffWatchReconnect: WatchReconnect {
  private let sleep: @Sendable (Duration) async throws -> Void

  public init(sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }) {
    self.sleep = sleep
  }

  public func wait(failures: Int) async throws { try await sleep(watchBackoff(failures: failures)) }
  public func connected() async {}
}

/// One probe for all the watches of a cluster. After its own backoff each watch waits
/// for the probe to find the cluster answering, then starts at random within
/// `releaseSpread`, so that they do not reach an API server that has just come back at once.
public actor SharedWatchReconnect: WatchReconnect {
  /// Resolves to true when the cluster answers. A throw counts as no answer.
  public typealias Probe = @Sendable () async throws -> Bool

  public static let releaseSpread = Duration.seconds(2)

  private let probe: Probe
  private let sleep: @Sendable (Duration) async throws -> Void
  private let random: @Sendable () -> Double
  private var inFlight: Task<Bool, Never>?

  /// True while the last probe found no answer, so that a view can say its data may be old.
  public private(set) var isClusterUnreachable = false

  public init(
    probe: @escaping Probe,
    sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) },
    random: @escaping @Sendable () -> Double = { Double.random(in: 0..<1) }
  ) {
    self.probe = probe
    self.sleep = sleep
    self.random = random
  }

  public func wait(failures: Int) async throws {
    let backoff = watchBackoff(failures: failures)
    if backoff > .zero { try await sleep(backoff * (0.75 + 0.25 * random())) }

    var attempt = 0

    while true {
      if try await check() { break }
      try await sleep(probeDelay(attempt: attempt) * (0.75 + 0.25 * random()))
      attempt += 1
    }

    try await sleep(Self.releaseSpread * random())
  }

  public func connected() {
    isClusterUnreachable = false
  }

  /// Shares one probe among all waiting watches.
  private func check() async throws -> Bool {
    let task: Task<Bool, Never>
    if let inFlight {
      task = inFlight
    } else {
      let probe = probe
      task = Task { (try? await probe()) ?? false }
      inFlight = task
    }

    let answered = await task.value
    inFlight = nil
    isClusterUnreachable = !answered
    try Task.checkCancellation()
    return answered
  }
}
