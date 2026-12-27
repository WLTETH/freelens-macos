/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation
import Testing

@testable import SidecarClient

@Suite struct PipeHandshakeTests {
  private func decode(_ change: (inout [String: JSONValue]) -> Void) throws -> PipeHandshake {
    guard case .object(var fields) = try Fixtures.json(Fixtures.handshakeName) else {
      Issue.record("The handshake fixture is not an object")
      throw FrameDecodeError(.badFrame, "fixture")
    }
    change(&fields)
    return try PipeHandshake.decode(try JSONValue.object(fields).serialized())
  }

  private func setting(_ section: String, _ key: String, to value: JSONValue?) -> (inout [String: JSONValue]) -> Void {
    { fields in
      guard case .object(var members) = fields[section] else { return }
      members[key] = value
      fields[section] = .object(members)
    }
  }

  @Test func decodesTheFixture() throws {
    let handshake = try Fixtures.handshake

    #expect(handshake.protocolVersion == 1)
    #expect(
      handshake.control == .init(host: "127.0.0.1", port: 49152, token: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQ"))
    #expect(handshake.proxy.port == 49153)
    #expect(handshake.proxy.token == "dGVzdC1wcm94eS10b2tlbg")
    #expect(handshake.proxy.certificateSha256 == "3a7bd3e2360a3d29eea436fcfb7e44c735d117c42d1c1835420b6b9942dd4f1b")
    #expect(handshake.controlURL.absoluteString == "ws://127.0.0.1:49152/")
  }

  @Test func acceptsATrailingNewline() throws {
    var data = try Fixtures.data(Fixtures.handshakeName)
    data.append(UInt8(ascii: "\n"))
    #expect(try PipeHandshake.decode(data) == (try Fixtures.handshake))
  }

  static let shortToken = "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"  // 42 characters
  static let badTokens: [JSONValue] = [
    .string("dGVzdC1jb250cm9sLXRva2Vu"),
    .string(shortToken),
    .string(""),
    .string(shortToken + "+"),
    .string(shortToken + "/"),
    .string(shortToken + "a="),
    .string(shortToken + "é"),
    .number(1),
    .null,
  ]

  @Test(arguments: badTokens)
  func rejectsAControlToken(token: JSONValue) {
    #expect(throws: FrameDecodeError.self) { try decode(setting("control", "token", to: token)) }
  }

  @Test func acceptsAControlTokenOf43Base64URLCharacters() throws {
    let token = "AAAAAAAAAAAAAAAAAAAAA-_z9z9z9z9z9z9z9z9z9z9"
    #expect(token.count == 43)
    #expect(try decode(setting("control", "token", to: .string(token))).control.token == token)
  }

  static let badPorts: [JSONValue] = [.number(0), .number(-1), .number(65536), .number(1.5), .string("49152"), .null]

  @Test(arguments: ["control", "proxy"], badPorts)
  func rejectsAPort(section: String, port: JSONValue) {
    #expect(throws: FrameDecodeError.self) { try decode(setting(section, "port", to: port)) }
  }

  @Test(arguments: [1, 65535])
  func acceptsTheEdgePorts(port: Int) throws {
    #expect(try decode(setting("control", "port", to: .number(Double(port)))).control.port == port)
    #expect(try decode(setting("proxy", "port", to: .number(Double(port)))).proxy.port == port)
  }

  static let badHosts: [JSONValue] = [
    .string("0.0.0.0"), .string("localhost"), .string("::1"), .string("127.0.0.2"), .null,
  ]

  @Test(arguments: badHosts)
  func rejectsAControlHostOtherThanLoopback(host: JSONValue) {
    #expect(throws: FrameDecodeError.self) { try decode(setting("control", "host", to: host)) }
  }

  @Test(arguments: [
    JSONValue.string("3A7BD3E2360A3D29EEA436FCFB7E44C735D117C42D1C1835420B6B9942DD4F1B"),
    .string("3a7bd3e2360a3d29eea436fcfb7e44c735d117c42d1c1835420b6b9942dd4f1"),
    .string("3a7bd3e2360a3d29eea436fcfb7e44c735d117c42d1c1835420b6b9942dd4f1b0"),
    .string("3a:7b"),
    .null,
  ])
  func rejectsACertificateDigest(digest: JSONValue) {
    #expect(throws: FrameDecodeError.self) { try decode(setting("proxy", "certificateSha256", to: digest)) }
  }

  @Test func rejectsAProxyTokenThatIsNotAString() {
    #expect(throws: FrameDecodeError.self) { try decode(setting("proxy", "token", to: 1)) }
  }

  @Test func rejectsAnotherProtocolVersion() {
    #expect(throws: FrameDecodeError(.unsupportedVersion, "Handshake version is not supported")) {
      try decode { $0["protocolVersion"] = 2 }
    }
  }

  @Test func rejectsTheWrongShape() {
    #expect(throws: FrameDecodeError.self) { try decode { $0["type"] = "ready" } }
    #expect(throws: FrameDecodeError.self) { try decode { $0["proxy"] = nil } }
    #expect(throws: FrameDecodeError.self) { try decode { $0["control"] = "127.0.0.1" } }
    #expect(throws: FrameDecodeError.self) { try PipeHandshake.decode(Data("not json".utf8)) }
  }

  @Test func keepsTheTokensOutOfItsDescriptions() throws {
    let handshake = try Fixtures.handshake
    var dumped = ""
    dump(handshake, to: &dumped)

    for text in [
      String(describing: handshake), String(reflecting: handshake), dumped, "\(handshake.control)",
      "\(handshake.proxy)",
    ] {
      #expect(!text.contains(handshake.control.token))
      #expect(!text.contains(handshake.proxy.token))
    }
  }
}
