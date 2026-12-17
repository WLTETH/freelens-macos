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

/// The own wait of a watch that failed `failures` times in a row before it waits for the
/// cluster: none for the first, then 5 seconds doubling up to a minute.
public func watchBackoff(failures: Int) -> Duration {
  failures <= 1 ? .zero : .milliseconds(min(60_000, 5_000 * (1 << min(failures - 2, 10))))
}

/// The wait before the probe that follows `attempt` failed probes.
public func probeDelay(attempt: Int) -> Duration {
  .milliseconds(min(10_000, 2_000 * (1 << min(attempt, 10))))
}

/// A watch that waits a flat 5 seconds, as the store of the TypeScript does without a
/// coordinator.
public struct BackoffWatchReconnect: WatchReconnect {
  private let sleep: @Sendable (Duration) async throws -> Void

  public init(sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }) {
    self.sleep = sleep
  }

  public func wait(failures: Int) async throws { try await sleep(.seconds(5)) }
  public func connected() async {}
}

/// One probe for all the watches of a cluster: a port of `createWatchReconnect`. A failed
/// watch waits its own backoff, then joins the waiting watches. One probe timer serves them
/// all, with a delay that grows with the failed probes. They start again, at random within
/// `releaseSpread`, once a probe is answered or a watch connects, so that they do not reach
/// an API server that has just come back all at once.
public actor SharedWatchReconnect: WatchReconnect {
  /// Resolves to true when the cluster answers. A throw counts as no answer.
  public typealias Probe = @Sendable () async throws -> Bool

  public static let releaseSpread = Duration.milliseconds(2_000)

  private final class Waiting {
    var continuation: CheckedContinuation<Void, Error>?
    var timer: Task<Void, Never>?
  }

  private let probe: Probe
  private let sleep: @Sendable (Duration) async throws -> Void
  private let random: @Sendable () -> Double
  private let onUnreachableChange: (@Sendable (Bool) -> Void)?

  private var waiting: [UUID: Waiting] = [:]
  private var inBackoff: [UUID: Waiting] = [:]
  private var releasing: [UUID: Waiting] = [:]
  private var probeTimer: Task<Void, Never>?
  private var probing = false
  private var attempt = 0
  // Tells apart the result of a probe sent before the waiting watches were released, which
  // must not mark a cluster that answers as unreachable.
  private var generation = 0

  /// True while the cluster did not answer the last probe, so that a view can say its data
  /// may be out of date.
  public private(set) var isClusterUnreachable = false

  /// `onUnreachableChange` is called with every change of `isClusterUnreachable`, in order, on
  /// the actor.
  public init(
    probe: @escaping Probe,
    sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) },
    random: @escaping @Sendable () -> Double = { Double.random(in: 0..<1) },
    onUnreachableChange: (@Sendable (Bool) -> Void)? = nil
  ) {
    self.probe = probe
    self.sleep = sleep
    self.random = random
    self.onUnreachableChange = onUnreachableChange
  }

  /// Up to a quarter is taken off each wait, so that the watches of several clusters that
  /// failed together do not retry together.
  private func jitter(_ duration: Duration) -> Duration {
    let milliseconds = Double(duration.components.seconds) * 1_000 + Double(duration.components.attoseconds) / 1e15
    return .milliseconds((milliseconds * (0.75 + 0.25 * random())).rounded())
  }

  public func wait(failures: Int) async throws {
    let id = UUID()

    try await withTaskCancellationHandler {
      try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
        if Task.isCancelled {
          continuation.resume(throwing: CancellationError())
          return
        }

        let entry = Waiting()
        entry.continuation = continuation
        let backoff = watchBackoff(failures: failures)

        if backoff > .zero {
          inBackoff[id] = entry
          let delay = jitter(backoff)
          let sleep = sleep
          entry.timer = Task { [weak self] in
            do { try await sleep(delay) } catch { return }
            await self?.join(id)
          }
        } else {
          waiting[id] = entry
          scheduleProbe()
        }
      }
    } onCancel: {
      Task { await self.cancel(id) }
    }
  }

  /// The own wait of a watch is over.
  private func join(_ id: UUID) {
    guard let entry = inBackoff.removeValue(forKey: id) else { return }
    entry.timer = nil
    waiting[id] = entry
    scheduleProbe()
  }

  private func cancel(_ id: UUID) {
    let entry = waiting.removeValue(forKey: id) ?? inBackoff.removeValue(forKey: id) ?? releasing.removeValue(forKey: id)
    entry?.timer?.cancel()
    entry?.continuation?.resume(throwing: CancellationError())
    entry?.continuation = nil
  }

  private func setUnreachable(_ value: Bool) {
    guard isClusterUnreachable != value else { return }
    isClusterUnreachable = value
    onUnreachableChange?(value)
  }

  /// A watch connected: the cluster answers, so every waiting watch may start.
  public func connected() { release() }

  /// Something suggests the cluster may answer again, such as the network coming back:
  /// probe now rather than at the next scheduled probe.
  public func wake() {
    guard !probing, !waiting.isEmpty else { return }
    probeTimer?.cancel()
    runProbe()
  }

  private func release() {
    probeTimer?.cancel()
    probeTimer = nil
    attempt = 0
    generation += 1
    setUnreachable(false)

    let spread = Self.releaseSpread
    for (id, entry) in waiting {
      let delay = spread * random()
      let sleep = sleep
      releasing[id] = entry
      entry.timer = Task { [weak self] in
        do { try await sleep(delay) } catch { return }
        await self?.start(id)
      }
    }

    waiting.removeAll()
  }

  /// The watch may start again.
  private func start(_ id: UUID) {
    guard let entry = releasing.removeValue(forKey: id) else { return }
    entry.continuation?.resume()
    entry.continuation = nil
  }

  private func runProbe() {
    probeTimer = nil
    guard !waiting.isEmpty else { return }

    let sentIn = generation
    probing = true
    let probe = probe
    Task {
      let answered = (try? await probe()) ?? false
      self.probeFinished(answered: answered, sentIn: sentIn)
    }
  }

  private func probeFinished(answered: Bool, sentIn: Int) {
    probing = false

    if sentIn == generation {
      if answered {
        release()
        return
      }

      attempt += 1
      setUnreachable(true)
    }

    // Also after a result that came too late: watches that started waiting while it was
    // out still need a probe.
    scheduleProbe()
  }

  private func scheduleProbe() {
    guard !probing, probeTimer == nil, !waiting.isEmpty else { return }

    let delay = jitter(probeDelay(attempt: attempt))
    let sleep = sleep
    probeTimer = Task { [weak self] in
      do { try await sleep(delay) } catch { return }
      await self?.probeTimerFired()
    }
  }

  // A wake() between the end of the sleep and this call has started a probe already; a second
  // one would answer for the same generation and run past `probing`. Not private, for the test.
  func probeTimerFired() {
    guard !probing else { return }
    runProbe()
  }
}
