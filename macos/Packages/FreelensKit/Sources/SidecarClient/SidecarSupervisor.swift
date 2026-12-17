/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation

/// A live sidecar: its control channel and its proxy.
public final class SidecarConnection: Sendable {
  public let pid: pid_t
  public let channel: ControlChannel
  public let proxy: ProxyClient

  init(pid: pid_t, channel: ControlChannel, proxy: ProxyClient) {
    self.pid = pid
    self.channel = channel
    self.proxy = proxy
  }
}

/// When the supervisor starts a sidecar again after it exited or lost its channel.
public struct RestartPolicy: Sendable, Hashable {
  /// The most restarts within `window`. One more puts the supervisor in `failed`.
  public var maxRestarts: Int
  public var window: Duration
  public var initialDelay: Duration
  public var maxDelay: Duration

  public init(
    maxRestarts: Int = 5, window: Duration = .seconds(60), initialDelay: Duration = .milliseconds(500),
    maxDelay: Duration = .seconds(30)
  ) {
    self.maxRestarts = maxRestarts
    self.window = window
    self.initialDelay = initialDelay
    self.maxDelay = maxDelay
  }

  /// The wait before restart number `attempt` (1 for the first): doubles each time.
  public func delay(forAttempt attempt: Int) -> Duration {
    let factor = 1 << min(max(attempt - 1, 0), 20)
    return min(initialDelay * factor, maxDelay)
  }
}

/// How the supervisor checks that a running sidecar still answers.
public struct Heartbeat: Sendable, Hashable {
  /// The time between two pings.
  public var interval: Duration
  /// How long the sidecar has to answer a ping. Without an answer, the supervisor stops the
  /// sidecar and starts it again.
  public var timeout: Duration

  public init(interval: Duration = .seconds(10), timeout: Duration = .seconds(5)) {
    self.interval = interval
    self.timeout = timeout
  }
}

/// Starts the sidecar, connects to it, and starts it again when it crashes or its
/// control channel closes, or when it stops answering pings.
public actor SidecarSupervisor {
  public enum State: Sendable {
    case idle
    /// Starting the sidecar; `attempt` is 0 for the first start.
    case starting(attempt: Int)
    case running(SidecarConnection)
    case waitingToRestart(attempt: Int, reason: SidecarClientError, delay: Duration)
    /// Gave up after too many restarts, or at once with `alreadyRunning`.
    case failed(SidecarClientError)
    case stopped
  }

  public typealias Connector =
    @Sendable (PipeHandshake, ControlChannel.ClientInfo) async throws -> ControlChannel

  /// Opens the control channel over `URLSessionControlTransport`.
  public static let defaultConnector: Connector = { handshake, client in
    let transport = try await URLSessionControlTransport.connect(to: handshake)
    return try await ControlChannel.open(transport: transport, client: client)
  }

  public private(set) var state: State = .idle

  private let launch: SidecarLaunchConfiguration
  private let client: ControlChannel.ClientInfo
  private let policy: RestartPolicy
  private let heartbeat: Heartbeat
  private let connector: Connector
  private var observers: [UUID: AsyncStream<State>.Continuation] = [:]
  private var runTask: Task<Void, Never>?
  private var process: SidecarProcess?
  private var connection: SidecarConnection?
  private var stopping = false
  private var restarts: [ContinuousClock.Instant] = []

  public init(
    launch: SidecarLaunchConfiguration, client: ControlChannel.ClientInfo, restartPolicy: RestartPolicy = .init(),
    heartbeat: Heartbeat = .init(), connector: @escaping Connector = SidecarSupervisor.defaultConnector
  ) {
    self.launch = launch
    self.client = client
    self.policy = restartPolicy
    self.heartbeat = heartbeat
    self.connector = connector
  }

  /// The states from now on, starting with the current one.
  public func states() -> AsyncStream<State> {
    let id = UUID()
    let (stream, continuation) = AsyncStream<State>.makeStream(bufferingPolicy: .unbounded)
    continuation.yield(state)
    continuation.onTermination = { [weak self] _ in
      Task { await self?.removeObserver(id) }
    }
    observers[id] = continuation
    return stream
  }

  public var currentConnection: SidecarConnection? { connection }

  /// Starts the sidecar. Does nothing when it already runs. After `failed`, starts it
  /// again with a fresh restart count.
  public func start() {
    guard runTask == nil else { return }
    stopping = false
    restarts = []
    runTask = Task { await self.run() }
  }

  /// Closes the channel, stops the sidecar and waits until it exited. After `failed`, when
  /// nothing runs, only moves to `stopped`.
  public func stop() async {
    guard let runTask else {
      if case .failed = state { set(.stopped) }
      return
    }
    stopping = true
    runTask.cancel()
    await connection?.channel.close()
    process?.terminate()
    await runTask.value
    self.runTask = nil
    set(.stopped)
  }

  /// For the quit of the app, which cannot wait: returns at once, stops the sidecar in a task of
  /// its own, and calls `reply` once the sidecar exited.
  public nonisolated func stopBeforeQuit(reply: @escaping @Sendable () async -> Void) {
    Task {
      await stop()
      await reply()
    }
  }

  private func run() async {
    var attempt = 0

    while !stopping {
      set(.starting(attempt: attempt))
      let reason = await runOnce()

      guard !stopping else { break }

      guard !Self.isAlreadyRunning(reason) else {
        // A restart meets the same lock; the user has to quit the other Freelens.
        runTask = nil
        set(.failed(.alreadyRunning))
        return
      }

      let now = ContinuousClock.now
      restarts = restarts.filter { now - $0 < policy.window }
      guard restarts.count < policy.maxRestarts else {
        // Clear the task, so that `start()` can try again.
        runTask = nil
        set(.failed(reason))
        return
      }
      restarts.append(now)
      attempt += 1

      let delay = policy.delay(forAttempt: attempt)
      set(.waitingToRestart(attempt: attempt, reason: reason, delay: delay))
      try? await Task.sleep(for: delay)
    }
  }

  /// Starts one sidecar, connects, and returns why it ended.
  private func runOnce() async -> SidecarClientError {
    let launched: SidecarProcess
    let channel: ControlChannel

    do {
      let (process, handshake) = try await SidecarProcess.launch(launch)
      launched = process
      self.process = process

      do {
        channel = try await connector(handshake, client)
      } catch {
        process.terminate()
        _ = await process.waitForExit()
        return Self.clientError(error)
      }

      let connection = SidecarConnection(pid: process.pid, channel: channel, proxy: ProxyClient(handshake: handshake))
      self.connection = connection

      if stopping {
        await channel.close()
      } else {
        set(.running(connection))
      }
    } catch {
      return Self.clientError(error)
    }

    let reason = await withTaskGroup(of: SidecarClientError.self) { group in
      group.addTask { .sidecarExited(status: await launched.waitForExit()) }
      group.addTask { await channel.waitUntilClosed() }
      group.addTask { [heartbeat] in await Self.beat(channel, heartbeat) }
      let first = await group.next()!
      // Ends the heartbeat; the other two end with the channel and the process.
      group.cancelAll()
      // A sidecar without its channel is of no use; stop it and wait for both to end.
      await channel.close()
      launched.terminate()
      await group.waitForAll()
      return first
    }

    connection?.proxy.invalidate()
    connection = nil
    process = nil
    return reason
  }

  /// Pings the sidecar until a ping fails, and returns why. A sidecar whose main loop is
  /// blocked keeps its socket open but does not answer: that is a `timeout`.
  private static func beat(_ channel: ControlChannel, _ heartbeat: Heartbeat) async -> SidecarClientError {
    while true {
      do {
        try await Task.sleep(for: heartbeat.interval)
      } catch {
        return .closed(code: nil)
      }

      do {
        try await channel.ping(timeout: heartbeat.timeout)
      } catch {
        return error as? SidecarClientError ?? .closed(code: nil)
      }
    }
  }

  /// Whether the sidecar exited because another Freelens holds the lock of its data.
  static func isAlreadyRunning(_ reason: SidecarClientError) -> Bool {
    guard case .sidecarExited(let status) = reason else { return false }
    return status & 0x7F == 0 && (status >> 8) & 0xFF == SidecarClientError.alreadyRunningExitCode
  }

  private static func clientError(_ error: Error) -> SidecarClientError {
    error as? SidecarClientError ?? .launchFailed(String(describing: error))
  }

  private func set(_ newState: State) {
    state = newState
    for observer in observers.values { observer.yield(newState) }
  }

  private func removeObserver(_ id: UUID) {
    observers[id] = nil
  }
}
