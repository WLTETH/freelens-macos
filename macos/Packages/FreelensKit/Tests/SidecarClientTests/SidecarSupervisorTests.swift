/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Darwin
import Foundation
import Synchronization
import Testing

@testable import SidecarClient

@Suite struct SidecarSupervisorTests {
  static let client = ControlChannel.ClientInfo(name: "FreelensApp", version: "1.0.0")
  static let quickRestarts = RestartPolicy(
    maxRestarts: 3, window: .seconds(60), initialDelay: .milliseconds(10), maxDelay: .milliseconds(50))
  static let runningSidecar = #"{ tr -d '\n' < "$1"; echo; } >&3; exec 3>&-; exec sleep 30"#

  /// Connects every sidecar over a memory transport that already holds `ready`, and
  /// keeps the transports so that a test can close one.
  final class Connector: Sendable {
    let transports = Mutex<[MemoryTransport]>([])
    let failure = Mutex<SidecarClientError?>(nil)
    /// Whether the sidecars answer `ping` with `pong`, as a sidecar with a free main loop does.
    let answersPings: Bool
    let pings = Mutex(0)

    init(answersPings: Bool = false) {
      self.answersPings = answersPings
    }

    var connect: SidecarSupervisor.Connector {
      { [self] _, client in
        if let failure = failure.withLock({ $0 }) { throw failure }
        let transport = MemoryTransport()
        try await transport.deliver(fixture: "ready.json")
        transports.withLock { $0.append(transport) }
        let channel = try await ControlChannel.open(transport: transport, client: client)
        if answersPings {
          Task { [self] in
            for await text in transport.sent {
              guard case .ping(let nonce) = try? Frame.decode(text) else { continue }
              pings.withLock { $0 += 1 }
              await transport.deliver(Frame.pong(nonce: nonce).encoded())
            }
          }
        }
        return channel
      }
    }
  }

  /// A short name of a state, to compare states in tests.
  static func label(_ state: SidecarSupervisor.State) -> String {
    switch state {
    case .idle: "idle"
    case .starting(let attempt): "starting \(attempt)"
    case .running: "running"
    case .waitingToRestart(let attempt, let reason, _): "restart \(attempt) after \(reason)"
    case .failed(let reason): "failed \(reason)"
    case .stopped: "stopped"
    }
  }

  /// Collects the states until one matches `until`, or the time runs out.
  static func states(
    of supervisor: SidecarSupervisor, until done: @escaping @Sendable (SidecarSupervisor.State) -> Bool,
    timeout: Duration = .seconds(10)
  ) async throws -> [SidecarSupervisor.State] {
    let stream = await supervisor.states()
    return try await withDeadline(timeout) {
      var seen: [SidecarSupervisor.State] = []
      for await state in stream {
        seen.append(state)
        if done(state) { break }
      }
      return seen
    }
  }

  static func isRunningState(_ state: SidecarSupervisor.State) -> Bool {
    if case .running = state { true } else { false }
  }

  @Test func startsConnectsAndStops() async throws {
    let connector = Connector()
    let supervisor = SidecarSupervisor(
      launch: fakeSidecar(Self.runningSidecar), client: Self.client, connector: connector.connect)

    await supervisor.start()
    let seen = try await Self.states(of: supervisor, until: Self.isRunningState)
    #expect(seen.map(Self.label).suffix(2) == ["starting 0", "running"])

    let connection = try #require(await supervisor.currentConnection)
    #expect(isRunning(connection.pid))
    #expect(connection.channel.ready.sidecarVersion == "2.0.0")
    #expect(connection.proxy.baseURL.absoluteString == "https://127.0.0.1:49153")

    await supervisor.stop()
    #expect(Self.label(await supervisor.state) == "stopped")
    #expect(!isRunning(connection.pid))
    #expect(await connection.channel.isClosed)
    #expect(connector.transports.withLock { $0.count } == 1)
  }

  @Test func restartsASidecarThatCrashes() async throws {
    let connector = Connector()
    let supervisor = SidecarSupervisor(
      launch: fakeSidecar(#"{ tr -d '\n' < "$1"; echo; } >&3; exec 3>&-; sleep 0.3; exit 1"#), client: Self.client,
      restartPolicy: Self.quickRestarts, connector: connector.connect)

    await supervisor.start()
    let runs = Mutex(0)
    let seen = try await Self.states(of: supervisor) { state in
      Self.isRunningState(state)
        && runs.withLock { count in
          count += 1
          return count == 2
        }
    }
    await supervisor.stop()

    #expect(
      seen.map(Self.label).filter { $0 != "idle" } == [
        "starting 0", "running", "restart 1 after sidecarExited(status: 256)", "starting 1", "running",
      ])
  }

  @Test func restartsWhenTheControlChannelCloses() async throws {
    let connector = Connector()
    let supervisor = SidecarSupervisor(
      launch: fakeSidecar(Self.runningSidecar), client: Self.client, restartPolicy: Self.quickRestarts,
      connector: connector.connect)

    await supervisor.start()
    _ = try await Self.states(of: supervisor, until: Self.isRunningState)
    let first = try #require(await supervisor.currentConnection)

    let restarted = Task {
      try await Self.states(of: supervisor) { state in
        if case .running(let connection) = state { connection !== first } else { false }
      }
    }
    try await Task.sleep(for: .milliseconds(20))
    await connector.transports.withLock { $0[0] }.close(code: CloseCode.replaced)

    let seen = try await restarted.value
    #expect(seen.map(Self.label).contains("restart 1 after closed(code: Optional(4409))"))

    // The sidecar that lost its channel is stopped.
    for _ in 0..<100 where isRunning(first.pid) {
      try await Task.sleep(for: .milliseconds(20))
    }
    #expect(!isRunning(first.pid))
    await supervisor.stop()
  }

  @Test func restartsASidecarThatStopsAnsweringPings() async throws {
    // The memory transport never answers a ping, as a sidecar with a blocked main loop.
    let connector = Connector()
    let supervisor = SidecarSupervisor(
      launch: fakeSidecar(Self.runningSidecar), client: Self.client, restartPolicy: Self.quickRestarts,
      heartbeat: Heartbeat(interval: .milliseconds(50), timeout: .milliseconds(100)), connector: connector.connect)

    await supervisor.start()
    _ = try await Self.states(of: supervisor, until: Self.isRunningState)
    let first = try #require(await supervisor.currentConnection)

    let seen = try await Self.states(of: supervisor) { state in
      if case .waitingToRestart = state { true } else { false }
    }
    #expect(Self.label(seen.last!) == "restart 1 after timeout")

    for _ in 0..<150 where isRunning(first.pid) {
      try await Task.sleep(for: .milliseconds(20))
    }
    #expect(!isRunning(first.pid))
    #expect(await first.channel.isClosed)
    await supervisor.stop()
  }

  @Test func keepsASidecarThatAnswersPings() async throws {
    let connector = Connector(answersPings: true)
    let supervisor = SidecarSupervisor(
      launch: fakeSidecar(Self.runningSidecar), client: Self.client, restartPolicy: Self.quickRestarts,
      heartbeat: Heartbeat(interval: .milliseconds(30), timeout: .seconds(2)), connector: connector.connect)

    await supervisor.start()
    _ = try await Self.states(of: supervisor, until: Self.isRunningState)
    let first = try #require(await supervisor.currentConnection)

    for _ in 0..<250 where connector.pings.withLock({ $0 }) < 5 {
      try await Task.sleep(for: .milliseconds(20))
    }

    #expect(connector.pings.withLock { $0 } >= 5)
    #expect(await supervisor.currentConnection === first)
    #expect(Self.isRunningState(await supervisor.state))
    await supervisor.stop()
  }

  @Test func pingsEveryTenSecondsWithAFiveSecondTimeout() {
    #expect(Heartbeat() == Heartbeat(interval: .seconds(10), timeout: .seconds(5)))
  }

  @Test func givesUpAfterTooManyRestarts() async throws {
    let supervisor = SidecarSupervisor(
      launch: fakeSidecar("exit 2"), client: Self.client, restartPolicy: Self.quickRestarts,
      connector: Connector().connect)

    await supervisor.start()
    let seen = try await Self.states(of: supervisor) { state in
      if case .failed = state { true } else { false }
    }

    #expect(
      seen.map(Self.label).filter { $0.hasPrefix("starting") } == [
        "starting 0", "starting 1", "starting 2", "starting 3",
      ])
    #expect(Self.label(seen.last!) == "failed sidecarExited(status: 512)")

    // A new start after the failure tries again.
    await supervisor.start()
    let retried = try await Self.states(of: supervisor) { state in
      if case .failed = state { true } else { false }
    }
    #expect(retried.map(Self.label).filter { $0.hasPrefix("starting") }.count == 4)
  }

  @Test func doesNotRestartASidecarThatFindsAnotherFreelensRunning() async throws {
    let supervisor = SidecarSupervisor(
      launch: fakeSidecar("exit \(SidecarClientError.alreadyRunningExitCode)"), client: Self.client,
      restartPolicy: Self.quickRestarts, connector: Connector().connect)

    await supervisor.start()
    let seen = try await Self.states(of: supervisor) { state in
      if case .failed = state { true } else { false }
    }

    #expect(seen.map(Self.label).filter { $0 != "idle" } == ["starting 0", "failed alreadyRunning"])
    #expect(SidecarClientError.alreadyRunningExitCode == 75)
  }

  @Test func restartsASidecarThatIsKilledWithTheSameNumber() {
    // Signal 75 is not the exit code 75.
    #expect(!SidecarSupervisor.isAlreadyRunning(.sidecarExited(status: 75)))
    #expect(SidecarSupervisor.isAlreadyRunning(.sidecarExited(status: 75 << 8)))
    #expect(!SidecarSupervisor.isAlreadyRunning(.sidecarExited(status: 1 << 8)))
    #expect(!SidecarSupervisor.isAlreadyRunning(.timeout))
  }

  @Test func stopsAfterGivingUp() async throws {
    let supervisor = SidecarSupervisor(
      launch: fakeSidecar("exit 2"), client: Self.client, restartPolicy: RestartPolicy(maxRestarts: 0),
      connector: Connector().connect)

    await supervisor.start()
    _ = try await Self.states(of: supervisor) { state in
      if case .failed = state { true } else { false }
    }

    await supervisor.stop()
    #expect(Self.label(await supervisor.state) == "stopped")
  }

  @Test func publishesStoppedOnlyAfterASidecarThatIsStillStartingExited() async throws {
    let marker = FileManager.default.temporaryDirectory.appending(path: "sidecar-starting-\(UUID().uuidString).pid")
    defer { try? FileManager.default.removeItem(at: marker) }

    // On SIGTERM the sidecar closes the handshake pipe at once, but exits only 0.5 seconds later.
    let supervisor = SidecarSupervisor(
      launch: fakeSidecar(
        "trap 'exec 3>&-; sleep 0.5; exit 0' TERM; echo $$ > '\(marker.path)'; sleep 30 & wait"),
      client: Self.client, connector: Connector().connect)

    await supervisor.start()
    var pid: pid_t?
    let deadline = ContinuousClock.now + .seconds(10)
    while pid == nil, ContinuousClock.now < deadline {
      pid = (try? String(contentsOf: marker, encoding: .utf8)).flatMap {
        pid_t($0.trimmingCharacters(in: .whitespacesAndNewlines))
      }
      try await Task.sleep(for: .milliseconds(20))
    }
    let sidecar = try #require(pid)

    await supervisor.stop()

    #expect(Self.label(await supervisor.state) == "stopped")
    #expect(!isRunning(sidecar))
  }

  @Test func repliesToTheQuitOnlyAfterTheSidecarExited() async throws {
    let connector = Connector()
    let supervisor = SidecarSupervisor(
      launch: fakeSidecar(Self.runningSidecar), client: Self.client, connector: connector.connect)

    await supervisor.start()
    _ = try await Self.states(of: supervisor, until: Self.isRunningState)
    let connection = try #require(await supervisor.currentConnection)

    let (replies, continuation) = AsyncStream<Bool>.makeStream()
    supervisor.stopBeforeQuit {
      continuation.yield(!isRunning(connection.pid))
    }

    var iterator = replies.makeAsyncIterator()
    #expect(await iterator.next() == true)
    #expect(Self.label(await supervisor.state) == "stopped")
  }

  @Test func restartsWhenTheConnectionIsRefused() async throws {
    let connector = Connector()
    connector.failure.withLock { $0 = .unauthorized }
    let supervisor = SidecarSupervisor(
      launch: fakeSidecar(Self.runningSidecar), client: Self.client,
      restartPolicy: RestartPolicy(maxRestarts: 1, initialDelay: .milliseconds(10)), connector: connector.connect)

    await supervisor.start()
    let seen = try await Self.states(of: supervisor) { state in
      if case .failed = state { true } else { false }
    }

    #expect(seen.map(Self.label).contains("restart 1 after unauthorized"))
    #expect(Self.label(seen.last!) == "failed unauthorized")
  }

  @Test func doublesTheDelayUpToTheMaximum() {
    let policy = RestartPolicy(initialDelay: .milliseconds(500), maxDelay: .seconds(3))

    #expect(
      (1...5).map(policy.delay(forAttempt:)) == [
        .milliseconds(500), .seconds(1), .seconds(2), .seconds(3), .seconds(3),
      ])
    #expect(policy.delay(forAttempt: 1000) == .seconds(3))
  }
}
