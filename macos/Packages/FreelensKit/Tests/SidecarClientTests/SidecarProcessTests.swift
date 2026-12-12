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
    let marker = FileManager.default.temporaryDirectory.appending(path: "sidecar-\(UUID().uuidString).pid")
    defer { try? FileManager.default.removeItem(at: marker) }

    await #expect(throws: SidecarClientError.timeout) {
      try await SidecarProcess.launch(
        fakeSidecar("echo $$ > '\(marker.path)'; exec sleep 30", handshakeTimeout: .milliseconds(300)))
    }

    let pid = try #require(
      pid_t(String(contentsOf: marker, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)))
    for _ in 0..<50 where isRunning(pid) {
      try await Task.sleep(for: .milliseconds(20))
    }
    #expect(!isRunning(pid))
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
