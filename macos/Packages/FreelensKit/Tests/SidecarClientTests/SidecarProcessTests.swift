/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Darwin
import Foundation
import Testing

@testable import SidecarClient

/// A stand-in for the sidecar: a shell script that gets the path of the handshake
/// fixture as `$1`.
func fakeSidecar(
  _ script: String, handshakeTimeout: Duration = .seconds(10)
) -> SidecarLaunchConfiguration {
  SidecarLaunchConfiguration(
    executableURL: URL(filePath: "/bin/sh"),
    arguments: ["-c", script, "sh", Fixtures.directory.appending(path: Fixtures.handshakeName).path],
    handshakeTimeout: handshakeTimeout, terminationGracePeriod: .seconds(2))
}

func isRunning(_ pid: pid_t) -> Bool {
  kill(pid, 0) == 0
}

/// Whether a process has `token` in its command line.
func processesMatching(_ token: String) throws -> Bool {
  let pgrep = Process()
  pgrep.executableURL = URL(filePath: "/usr/bin/pgrep")
  pgrep.arguments = ["-f", token]
  pgrep.standardOutput = FileHandle.nullDevice
  try pgrep.run()
  pgrep.waitUntilExit()
  return pgrep.terminationStatus == 0
}

@Suite struct SidecarProcessTests {
  @Test func readsTheHandshakeFromDescriptor3() async throws {
    let (process, handshake) = try await SidecarProcess.launch(
      fakeSidecar(#"{ tr -d '\n' < "$1"; echo; } >&3; exec 3>&-; exec sleep 30"#))

    #expect(handshake == (try Fixtures.handshake))
    #expect(isRunning(process.pid))

    process.terminate()
    let status = await process.waitForExit()
    #expect(status & 0x7F == SIGTERM)
  }

  @Test func passesTheHandshakeArgumentLast() async throws {
    // The script writes the handshake only when `--handshake-fd=3` follows the
    // arguments of the configuration, as the real sidecar does.
    let (process, handshake) = try await SidecarProcess.launch(
      fakeSidecar(
        #"[ "$2" = "--handshake-fd=3" ] && [ -z "$3" ] || exit 7; { tr -d '\n' < "$1"; echo; } >&3; exec 3>&-; exec sleep 30"#
      ))
    defer { process.terminate() }

    #expect(SidecarProcess.handshakeArgument == "--handshake-fd=3")
    #expect(handshake == (try Fixtures.handshake))
  }

  @Test func givesTheSidecarNoTerminal() async throws {
    var master: Int32 = 0
    var slave: Int32 = 0
    #expect(openpty(&master, &slave, nil, nil, nil) == 0)
    defer {
      close(master)
      close(slave)
    }

    // The script exits without a handshake when descriptor 1 or 2 is a terminal.
    let (process, handshake) = try await SidecarProcess.launch(
      fakeSidecar(
        #"[ -t 1 ] || [ -t 2 ] && exit 8; { tr -d '\n' < "$1"; echo; } >&3; exec 3>&-; exec sleep 30"#),
      standardOutput: slave, standardError: slave)
    defer { process.terminate() }

    #expect(handshake == (try Fixtures.handshake))
  }

  @Test func passesAnotherDescriptorOfTheAppAsStandardOutput() async throws {
    let output = FileManager.default.temporaryDirectory.appending(path: "sidecar-out-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: output) }
    let file = open(output.path, O_WRONLY | O_CREAT, 0o600)
    defer { close(file) }

    let (process, _) = try await SidecarProcess.launch(
      fakeSidecar(
        #"echo hello; { tr -d '\n' < "$1"; echo; } >&3; exec 3>&-; exec sleep 30"#),
      standardOutput: file, standardError: 2)
    defer { process.terminate() }

    let text = try String(contentsOf: output, encoding: .utf8)
    #expect(text == "hello\n")
  }

  @Test func readsAHandshakeWithoutNewlineAtEOF() async throws {
    let (process, handshake) = try await SidecarProcess.launch(
      fakeSidecar(#"tr -d '\n' < "$1" >&3; exec 3>&-; exec sleep 30"#))
    defer { process.terminate() }

    #expect(handshake == (try Fixtures.handshake))
  }

  @Test func reportsASidecarThatExitsBeforeTheHandshake() async throws {
    await #expect(throws: SidecarClientError.sidecarExited(status: 3 << 8)) {
      try await SidecarProcess.launch(fakeSidecar("exit 3"))
    }
  }

  @Test func reportsAClosedPipeWithoutHandshake() async throws {
    await #expect(
      throws: SidecarClientError.handshakeFailed("The sidecar closed the handshake pipe without a handshake")
    ) {
      try await SidecarProcess.launch(fakeSidecar("exec 3>&-; exec sleep 30"))
    }
  }

  @Test func timesOutAndStopsTheSidecar() async throws {
    // The sidecar may not run its first command before the timeout, so it cannot report its
    // pid. A token in the arguments of the shell, which stays (no `exec`), finds it from the
    // moment it is spawned instead.
    let token = "sidecar-timeout-\(UUID().uuidString)"

    await #expect(throws: SidecarClientError.timeout) {
      try await SidecarProcess.launch(
        fakeSidecar(": \(token); sleep 30", handshakeTimeout: .milliseconds(300)))
    }

    // `for … where` would run pgrep on every round; stop at the first round without a match.
    let deadline = ContinuousClock.now + .seconds(5)
    while try processesMatching(token), ContinuousClock.now < deadline {
      try await Task.sleep(for: .milliseconds(20))
    }
    #expect(try !processesMatching(token))
  }

  @Test func refusesAnInvalidHandshake() async throws {
    await #expect(
      throws: SidecarClientError.invalidHandshake(
        FrameDecodeError(.unsupportedVersion, "Handshake version is not supported"))
    ) {
      try await SidecarProcess.launch(
        fakeSidecar(#"echo '{"type":"sidecar-ready","protocolVersion":2}' >&3; exec sleep 30"#))
    }
  }

  @Test func passesNoOtherDescriptorOfTheApp() async throws {
    // A descriptor without close-on-exec, well above the handshake descriptor.
    let null = open("/dev/null", O_RDONLY)
    let descriptor = fcntl(null, F_DUPFD, 40)
    close(null)
    #expect(descriptor >= 40)
    defer { close(descriptor) }

    // The script exits without a handshake when it inherited the descriptor.
    let (process, _) = try await SidecarProcess.launch(
      fakeSidecar(
        "if [ -e /dev/fd/\(descriptor) ]; then exit 9; fi; tr -d '\\n' < \"$1\" >&3; exec 3>&-; exec sleep 30"))
    process.terminate()
  }

  @Test func stopsTheChildrenOfASidecarThatExited() async throws {
    let marker = FileManager.default.temporaryDirectory.appending(path: "sidecar-child-\(UUID().uuidString).pid")
    defer { try? FileManager.default.removeItem(at: marker) }

    let (process, _) = try await SidecarProcess.launch(
      fakeSidecar(
        #"sleep 600 & echo $! > ""# + marker.path
          + #""; { tr -d '\n' < "$1"; echo; } >&3; exec 3>&-; sleep 0.2; exit 1"#
      ))
    #expect(await process.waitForExit() == 1 << 8)

    let child = try #require(
      pid_t(String(contentsOf: marker, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)))
    for _ in 0..<150 where isRunning(child) {
      try await Task.sleep(for: .milliseconds(20))
    }
    #expect(!isRunning(child))
  }

  @Test func killsAChildThatIgnoresSIGTERM() async throws {
    let marker = FileManager.default.temporaryDirectory.appending(path: "sidecar-child-\(UUID().uuidString).pid")
    defer { try? FileManager.default.removeItem(at: marker) }

    let (process, _) = try await SidecarProcess.launch(
      fakeSidecar(
        #"(trap '' TERM; exec sleep 600) & echo $! > ""# + marker.path
          + #""; { tr -d '\n' < "$1"; echo; } >&3; exec 3>&-; exec sleep 30"#
      ))
    process.terminate()
    _ = await process.waitForExit()

    let child = try #require(
      pid_t(String(contentsOf: marker, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)))
    // SIGKILL comes after the grace period of the fake sidecar, 2 seconds.
    for _ in 0..<200 where isRunning(child) {
      try await Task.sleep(for: .milliseconds(20))
    }
    #expect(!isRunning(child))
  }

  @Test func neverSignalsAfterTheExitIsRecorded() async throws {
    let (process, _) = try await SidecarProcess.launch(
      fakeSidecar(#"{ tr -d '\n' < "$1"; echo; } >&3; exec 3>&-; exec sleep 30"#))
    defer { kill(process.pid, SIGKILL) }

    // Play the exit watcher. While it reaps, the process ID may already belong to another
    // process; a `terminate` in that moment must wait for the recorded status, and then not
    // signal. Here the process still runs, so a signal would be seen.
    Self.recordExitWhileTerminating(process)

    try await Task.sleep(for: .milliseconds(100))
    #expect(isRunning(process.pid))
    #expect(process.exitStatus == 0)
  }

  /// Records an exit of `process` and calls `terminate` on another thread while it reaps.
  static func recordExitWhileTerminating(_ process: SidecarProcess) {
    let terminated = DispatchSemaphore(value: 0)
    var finishedWhileReaping = false
    _ = process.recordExit(0) {
      Thread {
        process.terminate()
        terminated.signal()
      }.start()
      finishedWhileReaping = terminated.wait(timeout: .now() + .milliseconds(300)) == .success
    }
    if !finishedWhileReaping { terminated.wait() }
  }

  @Test func reportsAMissingExecutable() async throws {
    let configuration = SidecarLaunchConfiguration(executableURL: URL(filePath: "/nonexistent/sidecar"))

    await #expect(throws: SidecarClientError.self) {
      try await SidecarProcess.launch(configuration)
    }
  }

  @Test func stopsTheSidecarWhenTheLaunchIsCancelled() async throws {
    let launch = Task { try await SidecarProcess.launch(fakeSidecar("exec sleep 30")) }
    try await Task.sleep(for: .milliseconds(200))
    launch.cancel()

    await #expect(throws: SidecarClientError.self) { try await launch.value }
  }
}
