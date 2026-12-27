/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Darwin
import Foundation
import Testing

@testable import SidecarClient

/// The tests of `macos/scripts/smoke.sh`: they start the real sidecar of a built app.
/// They run only when `FREELENS_SIDECAR_APP` names its `Freelens Sidecar.app`, so a
/// plain `swift test` skips them.
private let sidecarApp = ProcessInfo.processInfo.environment["FREELENS_SIDECAR_APP"]

/// `FREELENS_SMOKE_HOLD` is a file: the test writes the pid of the sidecar to it and
/// then waits to be killed, so that the script can check that the sidecar goes too.
private let holdFile = ProcessInfo.processInfo.environment["FREELENS_SMOKE_HOLD"]

private func realSidecar() throws -> (configuration: SidecarLaunchConfiguration, dataDirectory: URL) {
  let app = try #require(sidecarApp)
  // The directory keeps the sidecar away from the settings of an installed Freelens.
  let directory = URL(filePath: NSTemporaryDirectory()).appending(path: "freelens-smoke-\(UUID().uuidString)")
  try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

  var environment = ProcessInfo.processInfo.environment
  environment["FREELENS_INTEGRATION_TESTING_DIR"] = directory.path

  return (
    SidecarLaunchConfiguration(
      executableURL: URL(filePath: app).appending(path: "Contents/MacOS/Electron"),
      environment: environment, handshakeTimeout: .seconds(90), terminationGracePeriod: .seconds(10)),
    directory
  )
}

@Suite(.enabled(if: sidecarApp != nil && holdFile == nil)) struct SidecarSmokeTests {
  @Test func handshakeRequestAndCertificatePin() async throws {
    let (configuration, directory) = try realSidecar()
    defer { try? FileManager.default.removeItem(at: directory) }

    let (process, handshake) = try await SidecarProcess.launch(configuration)
    defer { process.terminate() }

    #expect(handshake.control.host == PipeHandshake.loopbackHost)
    #expect(handshake.proxy.certificateSha256.count == 64)

    // One request-channel answer: the version of the build.
    let transport = try await URLSessionControlTransport.connect(to: handshake)
    let channel = try await ControlChannel.open(
      transport: transport, client: .init(name: "FreelensSmoke", version: "0"))
    let version = try await channel.request("build-version")
    guard case .string(let text) = version else {
      Issue.record("build-version answered \(version), not a string")
      return
    }
    #expect(!text.isEmpty)
    #expect(channel.ready.sidecarVersion == text)

    // The pin over real TLS: the pinned certificate gets an HTTP answer from the proxy
    // (any status), and a different pin is refused during the TLS handshake.
    let proxy = ProxyClient(handshake: handshake)
    let (_, response) = try await proxy.session.data(for: proxy.request(path: "/"))
    #expect(response is HTTPURLResponse)
    proxy.invalidate()

    let wrongPin = PipeHandshake(
      protocolVersion: handshake.protocolVersion, control: handshake.control,
      proxy: .init(
        port: handshake.proxy.port, token: handshake.proxy.token,
        certificateSha256: String(repeating: "0", count: 64)))
    let pinned = ProxyClient(handshake: wrongPin)
    do {
      _ = try await pinned.session.data(for: pinned.request(path: "/"))
      Issue.record("The proxy session accepted a certificate that is not pinned")
    } catch {
      let code = (error as? URLError)?.code
      #expect(code == .cancelled || code == .serverCertificateUntrusted)
    }
    pinned.invalidate()

    await channel.close()
  }

  @Test func exitsOnSIGTERM() async throws {
    let (configuration, directory) = try realSidecar()
    defer { try? FileManager.default.removeItem(at: directory) }

    let (process, _) = try await SidecarProcess.launch(configuration)
    process.terminate()
    _ = await process.waitForExit()

    // The status can come before the leader is reaped, and a zombie still answers
    // `kill(pid, 0)`. Wait for ESRCH, for the grace period plus a second.
    var gone = false
    for _ in 0..<110 {
      if kill(process.pid, 0) == -1 && errno == ESRCH {
        gone = true
        break
      }
      try await Task.sleep(for: .milliseconds(100))
    }
    #expect(gone)
  }
}

/// Run by `smoke.sh` in its own process, which the script then kills outright.
@Suite(.enabled(if: sidecarApp != nil && holdFile != nil)) struct SidecarSmokeHoldTests {
  @Test func holdsTheSidecarUntilKilled() async throws {
    let (configuration, _) = try realSidecar()
    let (process, _) = try await SidecarProcess.launch(configuration)

    try "\(process.pid)\n".write(toFile: try #require(holdFile), atomically: true, encoding: .utf8)
    try await Task.sleep(for: .seconds(300))
  }
}
