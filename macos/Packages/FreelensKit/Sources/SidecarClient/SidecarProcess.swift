/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Darwin
import Foundation
import Synchronization

/// How to start the sidecar.
public struct SidecarLaunchConfiguration: Sendable {
  public var executableURL: URL
  public var arguments: [String]
  /// The environment of the sidecar. `nil` passes the environment of the app.
  /// Never put a secret here: the protocol keeps tokens out of the environment.
  public var environment: [String: String]?
  /// How long the sidecar has to write the pipe handshake.
  public var handshakeTimeout: Duration
  /// How long the sidecar has to exit after SIGTERM before it gets SIGKILL.
  public var terminationGracePeriod: Duration

  public init(
    executableURL: URL, arguments: [String] = [], environment: [String: String]? = nil,
    handshakeTimeout: Duration = .seconds(30), terminationGracePeriod: Duration = .seconds(5)
  ) {
    self.executableURL = executableURL
    self.arguments = arguments
    self.environment = environment
    self.handshakeTimeout = handshakeTimeout
    self.terminationGracePeriod = terminationGracePeriod
  }
}

/// Serializes the launches of the sidecar.
private let spawnLock = Mutex(())

/// A running sidecar process. It starts in a process group of its own, with the write
/// end of a pipe on file descriptor 3 and no other descriptor of the app.
///
/// The read end of that pipe carries the tokens. Between `pipe()` and the move of
/// both ends to close-on-exec descriptors (macOS has no `pipe2`), a process that
/// another thread of the app spawns inherits both ends, unless it is spawned with
/// `POSIX_SPAWN_CLOEXEC_DEFAULT`. The launches of the sidecar are serialized for that
/// reason, and every other spawn of the app must use `POSIX_SPAWN_CLOEXEC_DEFAULT`
/// too, or must not run while a sidecar starts.
public final class SidecarProcess: Sendable {
  /// The file descriptor of the pipe that carries the handshake, in the sidecar.
  public static let handshakeDescriptor: Int32 = 3
  /// The argument that tells the sidecar to write the handshake to `handshakeDescriptor`.
  /// `spawn` appends it after the arguments of the configuration.
  public static let handshakeArgument = "--handshake-fd=\(handshakeDescriptor)"
  /// The longest handshake line the client reads.
  static let maxHandshakeBytes = 64 * 1024

  private struct ExitState {
    var status: Int32?
    var waiters: [CheckedContinuation<Int32, Never>] = []
  }

  public let pid: pid_t
  private let gracePeriod: Duration
  private let exitState = Mutex(ExitState())

  private init(pid: pid_t, gracePeriod: Duration) {
    self.pid = pid
    self.gracePeriod = gracePeriod
  }

  /// Starts the sidecar and waits for its pipe handshake.
  public static func launch(_ configuration: SidecarLaunchConfiguration) async throws -> (
    SidecarProcess, PipeHandshake
  ) {
    try await launch(configuration, standardOutput: 1, standardError: 2)
  }

  /// `standardOutput` and `standardError` are the descriptors of the app that become
  /// descriptors 1 and 2 of the sidecar, unless they are terminals (see `spawn`).
  static func launch(
    _ configuration: SidecarLaunchConfiguration, standardOutput: Int32, standardError: Int32
  ) async throws -> (SidecarProcess, PipeHandshake) {
    // One lock over the pipe and the spawn: a second launch cannot inherit the ends
    // of this pipe before they are close-on-exec, or before the parent closes the
    // write end.
    let (readEnd, process) = try spawnLock.withLock { _ in
      let (readEnd, writeEnd) = try makePipe()

      do {
        let process = try spawn(
          configuration, handshakeWriteEnd: writeEnd, standardOutput: standardOutput, standardError: standardError)
        // Only the sidecar may hold the write end, or the read below never sees EOF.
        close(writeEnd)
        return (readEnd, process)
      } catch {
        close(readEnd)
        close(writeEnd)
        throw error
      }
    }

    process.watchExit()

    do {
      // Stopping the caller stops the sidecar, which closes the pipe and ends the read.
      let line = try await withTaskCancellationHandler {
        try await readHandshakeLine(from: readEnd, timeout: configuration.handshakeTimeout)
      } onCancel: {
        process.terminate()
      }

      do {
        return (process, try PipeHandshake.decode(line))
      } catch {
        throw SidecarClientError.invalidHandshake(error)
      }
    } catch SidecarClientError.closed {
      // The pipe closed without a handshake, most likely because the sidecar exited. A
      // cancelled caller still waits: the sidecar may take a moment to exit after SIGTERM.
      let wait = Task { try await withDeadline(.seconds(1), { await process.waitForExit() }) }
      if let status = try? await wait.value {
        throw SidecarClientError.sidecarExited(status: status)
      }
      await process.terminateAndWait()
      throw SidecarClientError.handshakeFailed("The sidecar closed the handshake pipe without a handshake")
    } catch {
      await process.terminateAndWait()
      throw error
    }
  }

  /// Stops the sidecar and waits until it exited, also when the caller is cancelled, so that
  /// a failed launch never leaves a sidecar behind.
  private func terminateAndWait() async {
    terminate()
    _ = await waitForExit()
  }

  /// The raw `waitpid` status, once the process exited.
  public var exitStatus: Int32? { exitState.withLock { $0.status } }

  /// Waits until the process exited and returns its raw `waitpid` status.
  public func waitForExit() async -> Int32 {
    await withCheckedContinuation { continuation in
      let status = exitState.withLock { state -> Int32? in
        if state.status == nil { state.waiters.append(continuation) }
        return state.status
      }
      if let status { continuation.resume(returning: status) }
    }
  }

  /// Sends SIGTERM to the process group of the sidecar, and SIGKILL after the grace
  /// period if the sidecar is still running. Once the sidecar exited, the exit watcher
  /// stops the rest of its group.
  public func terminate() {
    guard signalGroupWhileRunning(SIGTERM) else { return }

    let gracePeriod = gracePeriod
    Task { [self] in
      try? await Task.sleep(for: gracePeriod)
      signalGroupWhileRunning(SIGKILL)
    }
  }

  /// Signals the group unless the exit is recorded. The check and the signal hold the lock that
  /// `recordExit` reaps under, so a signal never reaches a reaped process ID that the system
  /// may have given to another process.
  @discardableResult
  private func signalGroupWhileRunning(_ signal: Int32) -> Bool {
    exitState.withLock { state in
      guard state.status == nil else { return false }
      signalGroup(signal)
      return true
    }
  }

  private func signalGroup(_ signal: Int32) {
    // The sidecar leads its own process group, so this also reaches its children.
    if killpg(pid, signal) != 0 { kill(pid, signal) }
  }

  /// Waits for the sidecar on a thread of its own. When it exited and left children,
  /// the status is published at once, but the process stays a zombie until the rest of
  /// its group is gone: the zombie keeps the group ID, so that `killpg` cannot reach
  /// another group. The rest of the group (the proxy, port forwards, shells) gets
  /// SIGTERM, and SIGKILL after the grace period.
  private func watchExit() {
    let pid = pid
    let gracePeriod = gracePeriod
    let thread = Thread { [self] in
      var info = siginfo_t()
      while waitid(P_PID, id_t(pid), &info, WEXITED | WNOWAIT) == -1 && errno == EINTR {}

      let status = Self.waitStatus(info)
      // Without other members nothing can join the group any more: reap at once, so
      // that the process is gone when the waiters hear of the exit.
      let leftChildren = Self.groupHasOtherMembers(pid)
      let waiters = recordExit(status) {
        if !leftChildren { Self.reap(pid) }
      }
      for waiter in waiters { waiter.resume(returning: status) }

      guard leftChildren else { return }

      killpg(pid, SIGTERM)
      let deadline = ContinuousClock.now + gracePeriod
      while Self.groupHasOtherMembers(pid), ContinuousClock.now < deadline {
        usleep(20_000)
      }
      if Self.groupHasOtherMembers(pid) { killpg(pid, SIGKILL) }
      Self.reap(pid)
    }
    thread.name = "SidecarProcess.waitpid"
    thread.start()
  }

  /// Records the exit status, then runs `reap`, under the lock that `terminate` signals under,
  /// and returns the waiters to resume.
  func recordExit(_ status: Int32, reap: () -> Void) -> [CheckedContinuation<Int32, Never>] {
    exitState.withLock { state in
      state.status = status
      reap()
      defer { state.waiters = [] }
      return state.waiters
    }
  }

  private static func reap(_ pid: pid_t) {
    var status: Int32 = 0
    while waitpid(pid, &status, 0) == -1 && errno == EINTR {}
  }

  /// The status as `waitpid` reports it, from what `waitid` reports.
  static func waitStatus(_ info: siginfo_t) -> Int32 {
    switch info.si_code {
    case CLD_EXITED: (info.si_status & 0xFF) << 8
    case CLD_DUMPED: (info.si_status & 0x7F) | 0x80
    default: info.si_status & 0x7F
    }
  }

  /// Whether a process other than the leader is still in the group of `leader`.
  static func groupHasOtherMembers(_ leader: pid_t) -> Bool {
    var members = [pid_t](repeating: 0, count: 256)
    let count = proc_listpgrppids(leader, &members, Int32(members.count * MemoryLayout<pid_t>.size))
    return members.prefix(Int(max(count, 0))).contains { $0 != leader && $0 != 0 }
  }

  private static func makePipe() throws -> (Int32, Int32) {
    var descriptors: [Int32] = [0, 0]
    guard pipe(&descriptors) == 0 else {
      throw SidecarClientError.launchFailed("pipe failed: \(String(cString: strerror(errno)))")
    }

    // Move both ends above the standard and handshake descriptors, close-on-exec, so
    // that `dup2` onto descriptor 3 never meets one of them.
    var moved: [Int32] = []
    for descriptor in descriptors {
      let copy = fcntl(descriptor, F_DUPFD_CLOEXEC, 10)
      close(descriptor)
      guard copy >= 0 else {
        moved.forEach { close($0) }
        throw SidecarClientError.launchFailed("fcntl failed: \(String(cString: strerror(errno)))")
      }
      moved.append(copy)
    }
    return (moved[0], moved[1])
  }

  private static func spawn(
    _ configuration: SidecarLaunchConfiguration, handshakeWriteEnd: Int32, standardOutput: Int32,
    standardError: Int32
  ) throws -> SidecarProcess {
    var fileActions: posix_spawn_file_actions_t?
    var attributes: posix_spawnattr_t?
    posix_spawn_file_actions_init(&fileActions)
    posix_spawnattr_init(&attributes)
    defer {
      posix_spawn_file_actions_destroy(&fileActions)
      posix_spawnattr_destroy(&attributes)
    }

    // Close every descriptor of the app in the sidecar except the ones named here.
    posix_spawn_file_actions_addopen(&fileActions, 0, "/dev/null", O_RDONLY, 0)
    // The sidecar logs to a file of its own, so it needs no terminal. A terminal that
    // goes away, such as the console of a debugger session, can leave a process that
    // opens it blocked in `open` for good, and then the sidecar never notices that the
    // app is gone. A terminal becomes /dev/null.
    for (source, target) in [(standardOutput, Int32(1)), (standardError, Int32(2))] {
      if isatty(source) != 0 {
        posix_spawn_file_actions_addopen(&fileActions, target, "/dev/null", O_WRONLY, 0)
      } else if source == target {
        posix_spawn_file_actions_addinherit_np(&fileActions, target)
      } else {
        posix_spawn_file_actions_adddup2(&fileActions, source, target)
      }
    }
    posix_spawn_file_actions_adddup2(&fileActions, handshakeWriteEnd, handshakeDescriptor)

    var defaultSignals = sigset_t()
    var noSignals = sigset_t()
    sigfillset(&defaultSignals)
    sigemptyset(&noSignals)
    posix_spawnattr_setsigdefault(&attributes, &defaultSignals)
    posix_spawnattr_setsigmask(&attributes, &noSignals)
    posix_spawnattr_setpgroup(&attributes, 0)
    posix_spawnattr_setflags(
      &attributes,
      Int16(POSIX_SPAWN_CLOEXEC_DEFAULT | POSIX_SPAWN_SETPGROUP | POSIX_SPAWN_SETSIGDEF | POSIX_SPAWN_SETSIGMASK))

    let path = configuration.executableURL.path
    // The sidecar writes the handshake only when it is told the descriptor.
    let argv = [path] + configuration.arguments + [handshakeArgument]
    let environment =
      configuration.environment ?? ProcessInfo.processInfo.environment
    let envp = environment.map { "\($0.key)=\($0.value)" }

    var pid: pid_t = 0
    let result = withCStrings(argv) { argvPointers in
      withCStrings(envp) { envPointers in
        posix_spawn(&pid, path, &fileActions, &attributes, argvPointers, envPointers)
      }
    }

    guard result == 0 else {
      throw SidecarClientError.launchFailed("posix_spawn \(path): \(String(cString: strerror(result)))")
    }

    return SidecarProcess(pid: pid, gracePeriod: configuration.terminationGracePeriod)
  }

  private static func withCStrings<R>(
    _ strings: [String], _ body: (UnsafePointer<UnsafeMutablePointer<CChar>?>) -> R
  ) -> R {
    var pointers = strings.map { strdup($0) }
    pointers.append(nil)
    defer { pointers.forEach { free($0) } }
    return pointers.withUnsafeBufferPointer { body($0.baseAddress!) }
  }

  /// Reads one line from `descriptor` and closes it. Throws `closed` at EOF without
  /// data, and `timeout` when the line does not come in time.
  static func readHandshakeLine(from descriptor: Int32, timeout: Duration) async throws -> Data {
    try await withCheckedThrowingContinuation { continuation in
      let thread = Thread {
        continuation.resume(with: Result { try readLineBlocking(from: descriptor, timeout: timeout) })
        close(descriptor)
      }
      thread.name = "SidecarProcess.handshake"
      thread.start()
    }
  }

  private static func readLineBlocking(from descriptor: Int32, timeout: Duration) throws -> Data {
    let deadline = ContinuousClock.now + timeout
    var line = Data()
    var buffer = [UInt8](repeating: 0, count: 4096)

    while true {
      let remaining = ContinuousClock.now.duration(to: deadline)
      guard remaining > .zero else { throw SidecarClientError.timeout }

      let milliseconds = remaining.components.seconds * 1000 + remaining.components.attoseconds / 1_000_000_000_000_000
      var pollDescriptor = pollfd(fd: descriptor, events: Int16(POLLIN), revents: 0)
      let ready = poll(&pollDescriptor, 1, Int32(clamping: max(milliseconds, 1)))

      if ready < 0 {
        if errno == EINTR { continue }
        throw SidecarClientError.launchFailed("poll failed: \(String(cString: strerror(errno)))")
      }
      if ready == 0 { continue }

      let count = read(descriptor, &buffer, buffer.count)
      if count < 0 {
        if errno == EINTR || errno == EAGAIN { continue }
        throw SidecarClientError.launchFailed("read failed: \(String(cString: strerror(errno)))")
      }
      if count == 0 {
        // EOF: the sidecar closed the pipe. A handshake without a newline still counts.
        guard !line.isEmpty else { throw SidecarClientError.closed(code: nil) }
        return line
      }

      let chunk = buffer[0..<count]
      if let newline = chunk.firstIndex(of: UInt8(ascii: "\n")) {
        line.append(contentsOf: chunk[..<newline])
        return line
      }
      line.append(contentsOf: chunk)

      guard line.count <= maxHandshakeBytes else {
        throw SidecarClientError.handshakeFailed("The handshake line is longer than \(maxHandshakeBytes) bytes")
      }
    }
  }
}
