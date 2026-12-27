/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation
import Testing

@testable import SidecarClient

@Suite struct URLSessionControlTransportTests {
  static let token = "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQ"
  static let client = ControlChannel.ClientInfo(name: "FreelensApp", version: "1.0.0")

  /// A sidecar that answers `hello` and the requests with the fixtures, and closes
  /// with code 4409 on a request to the channel `replace`.
  static func answeringFixtures(_ connection: MockSidecarConnection, _ text: String) {
    switch try? Frame.decode(text) {
    case .hello: connection.send((try? Fixtures.text("ready.json")) ?? "")
    case .request(_, "replace", _): connection.close(code: CloseCode.replaced)
    case .request("r-1", _, _): connection.send((try? Fixtures.text("response-ok.json")) ?? "")
    case .subscribe("s-1", _): connection.send((try? Fixtures.text("subscribed.json")) ?? "")
    case .subscribe("s-2", _): connection.send((try? Fixtures.text("error-subscribe.json")) ?? "")
    default: break
    }
  }

  private func handshake(port: Int, token: String = Self.token) throws -> PipeHandshake {
    let fixture = try Fixtures.handshake
    return PipeHandshake(
      protocolVersion: fixture.protocolVersion, control: .init(host: "127.0.0.1", port: port, token: token),
      proxy: fixture.proxy)
  }

  @Test func connectsWithTheTokenAndTalksToTheSidecar() async throws {
    let server = try MockSidecarServer(token: Self.token, onText: Self.answeringFixtures)
    defer { server.stop() }
    let port = try await server.start()

    let transport = try await URLSessionControlTransport.connect(to: try handshake(port: port))
    let channel = try await ControlChannel.open(transport: transport, client: Self.client)

    #expect(channel.ready.sidecarVersion == "2.0.0")
    #expect(try await channel.request("remove-cluster-context-from-kubeconfig") == .null)

    let subscription = try await channel.subscribe("catalog-entities")
    #expect(subscription.id == "s-1")
    await #expect(throws: ProtocolError.self) { try await channel.subscribe("nope") }

    #expect(server.authorizations.withLock { $0 } == ["Bearer \(Self.token)"])
    await channel.close()
  }

  @Test func reportsAWrongTokenAsUnauthorized() async throws {
    let server = try MockSidecarServer(token: Self.token, onText: Self.answeringFixtures)
    defer { server.stop() }
    let port = try await server.start()
    let wrongToken = String(Self.token.reversed())

    await #expect(throws: SidecarClientError.unauthorized) {
      try await URLSessionControlTransport.connect(to: try handshake(port: port, token: wrongToken))
    }
    #expect(server.authorizations.withLock { $0 } == ["Bearer \(wrongToken)"])
  }

  @Test func reportsAForbiddenUpgrade() async throws {
    let server = try MockSidecarServer(token: Self.token, forcedStatus: 403, onText: Self.answeringFixtures)
    defer { server.stop() }
    let port = try await server.start()

    await #expect(throws: SidecarClientError.forbidden) {
      try await URLSessionControlTransport.connect(to: try handshake(port: port))
    }
  }

  @Test func reportsTheCloseCodeOfTheSidecar() async throws {
    let server = try MockSidecarServer(token: Self.token, onText: Self.answeringFixtures)
    defer { server.stop() }
    let port = try await server.start()

    let transport = try await URLSessionControlTransport.connect(to: try handshake(port: port))
    let channel = try await ControlChannel.open(transport: transport, client: Self.client)

    await #expect(throws: SidecarClientError.closed(code: CloseCode.replaced)) {
      try await channel.request("replace")
    }
    #expect(await channel.waitUntilClosed() == .closed(code: CloseCode.replaced))
  }

  @Test func failsWhenNothingListens() async throws {
    let server = try MockSidecarServer(token: Self.token, onText: Self.answeringFixtures)
    let port = try await server.start()
    server.stop()
    try await Task.sleep(for: .milliseconds(50))

    await #expect(throws: SidecarClientError.self) {
      try await URLSessionControlTransport.connect(to: try handshake(port: port), timeout: .seconds(5))
    }
  }
}
