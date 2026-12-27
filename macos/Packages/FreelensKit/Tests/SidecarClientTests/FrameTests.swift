/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation
import Testing

@testable import SidecarClient

@Test func moduleName() {
  #expect(SidecarClientModule.name == "SidecarClient")
}

@Suite struct FrameFixtureTests {
  @Test func fixturesExist() {
    #expect(Fixtures.frameNames.count >= 12)
  }

  @Test(arguments: Fixtures.frameNames)
  func decodesAndEncodesBackUnchanged(name: String) throws {
    let frame = try Fixtures.frame(name)
    let encoded = try JSONValue.parse(Data(frame.encoded().utf8))

    #expect(encoded == (try Fixtures.json(name)))
    #expect(try Frame.decode(frame.encoded()) == frame)
  }

  @Test func coversEveryFrameType() throws {
    let types = Set(try Fixtures.frameNames.map { try Fixtures.frame($0).type })

    #expect(
      types == [
        "error", "event", "hello", "message", "ping", "pong", "ready", "request", "response", "subscribe",
        "subscribed", "unsubscribe",
      ])
  }

  @Test func decodesTheFieldsOfTheFixtures() throws {
    #expect(
      try Fixtures.frame("hello.json")
        == .hello(clientName: "FreelensApp", clientVersion: "1.0.0", protocolVersion: 1))
    #expect(
      try Fixtures.frame("ready.json")
        == .ready(protocolVersion: 1, sidecarVersion: "2.0.0", capabilities: ["request", "message", "subscribe"]))
    #expect(try Fixtures.frame("response-ok.json") == .response(id: "r-1", result: .ok(.null)))
    #expect(
      try Fixtures.frame("response-error.json")
        == .response(
          id: "r-2",
          result: .failure(
            ProtocolError(
              code: .channelNotFound, message: "No handler for channel", details: ["channel": "unknown"]))))
    #expect(
      try Fixtures.frame("error-subscribe.json")
        == .error(
          id: "s-2",
          error: ProtocolError(code: .channelNotFound, message: "No handler for channel", details: ["channel": "nope"])
        ))
    #expect(
      try Fixtures.frame("error.json")
        == .error(id: nil, error: ProtocolError(code: .badFrame, message: "Frame is not valid JSON")))
    #expect(
      try Fixtures.frame("event.json")
        == .event(id: "s-1", channel: "catalog-entities", payload: [["metadata": ["uid": "abc"]]]))
  }
}

@Suite struct FrameDecodeErrorTests {
  @Test(arguments: [
    ("{", ProtocolError.Code.badFrame),
    ("[]", .badFrame),
    ("\"text\"", .badFrame),
    (#"{"v":2,"type":"ping","nonce":"a"}"#, .unsupportedVersion),
    (#"{"v":"1","type":"ping","nonce":"a"}"#, .unsupportedVersion),
    (#"{"v":1.5,"type":"ping","nonce":"a"}"#, .unsupportedVersion),
    (#"{"type":"ping","nonce":"a"}"#, .unsupportedVersion),
    (#"{"v":1,"type":"nope"}"#, .unknownFrame),
    (#"{"v":1,"nonce":"a"}"#, .badFrame),
    (#"{"v":1,"type":"request","channel":"a","payload":1}"#, .badFrame),
    (#"{"v":1,"type":"request","id":"1","channel":"a"}"#, .badFrame),
    (#"{"v":1,"type":"response","id":"1","ok":false}"#, .badFrame),
    (#"{"v":1,"type":"response","id":"1","ok":true}"#, .badFrame),
    (#"{"v":1,"type":"response","id":"1","ok":"yes","payload":1}"#, .badFrame),
    (#"{"v":1,"type":"response","id":"1","ok":false,"error":{"code":"x"}}"#, .badFrame),
    (#"{"v":1,"type":"error","id":1,"error":{"code":"bad-frame","message":"x"}}"#, .badFrame),
    (#"{"v":1,"type":"error","error":"bad"}"#, .badFrame),
    (#"{"v":1,"type":"ready","protocolVersion":1,"sidecarVersion":"2","capabilities":[1]}"#, .badFrame),
    (#"{"v":1,"type":"hello","clientName":"a","clientVersion":"1","protocolVersion":1.5}"#, .badFrame),
    (#"{"v":1,"type":"ping","nonce":1}"#, .badFrame),
  ])
  func rejects(text: String, code: ProtocolError.Code) {
    #expect(throws: FrameDecodeError.self) { try Frame.decode(text) }
    do {
      _ = try Frame.decode(text)
    } catch {
      #expect(error.code == code)
    }
  }

  @Test func ignoresUnknownFields() throws {
    #expect(try Frame.decode(#"{"v":1,"type":"ping","nonce":"a","extra":{"x":1}}"#) == .ping(nonce: "a"))
  }

  @Test func keepsAnErrorCodeItDoesNotKnow() throws {
    let frame = try Frame.decode(#"{"v":1,"type":"error","error":{"code":"later","message":"m"}}"#)
    #expect(frame == .error(id: nil, error: ProtocolError(code: "later", message: "m")))
  }

  @Test func keepsThePayloadTypesApart() throws {
    let frame = try Frame.decode(
      #"{"v":1,"type":"message","channel":"c","payload":[true,1,1.5,"1",null,{"a":false}]}"#)
    #expect(frame == .message(channel: "c", payload: [true, 1, 1.5, "1", nil, ["a": false]]))
  }
}
