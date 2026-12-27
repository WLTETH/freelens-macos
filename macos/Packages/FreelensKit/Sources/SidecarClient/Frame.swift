/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation

/// The version of the sidecar protocol that this client speaks.
public let sidecarProtocolVersion = 1

/// The largest frame the protocol allows, in bytes.
public let maxFrameBytes = 16 * 1024 * 1024

/// The close codes of the control channel.
public enum CloseCode {
  public static let normal = 1000
  public static let badFrame = 4400
  public static let unsupportedVersion = 4401
  public static let replaced = 4409
  public static let stopping = 4500
}

/// One frame of the control channel. The rules are in `macos/contract/protocol.md`,
/// and `packages/core/src/main/native-bridge/protocol.ts` is the TypeScript side.
public enum Frame: Sendable, Hashable {
  case hello(clientName: String, clientVersion: String, protocolVersion: Int)
  case ready(protocolVersion: Int, sidecarVersion: String, capabilities: [String])
  case request(id: String, channel: String, payload: JSONValue)
  case response(id: String, result: ResponseResult)
  case message(channel: String, payload: JSONValue)
  case subscribe(id: String, channel: String)
  case subscribed(id: String)
  case unsubscribe(id: String)
  case event(id: String, channel: String, payload: JSONValue)
  case ping(nonce: String)
  case pong(nonce: String)
  /// With `id`, the answer to a failed `subscribe`.
  case error(id: String?, error: ProtocolError)

  public enum ResponseResult: Sendable, Hashable {
    case ok(JSONValue)
    case failure(ProtocolError)
  }

  /// The `type` field of the frame.
  public var type: String {
    switch self {
    case .hello: "hello"
    case .ready: "ready"
    case .request: "request"
    case .response: "response"
    case .message: "message"
    case .subscribe: "subscribe"
    case .subscribed: "subscribed"
    case .unsubscribe: "unsubscribe"
    case .event: "event"
    case .ping: "ping"
    case .pong: "pong"
    case .error: "error"
    }
  }

  /// Decodes a frame with the same checks as `decodeFrame` of the TypeScript side.
  public static func decode(_ data: Data) throws(FrameDecodeError) -> Frame {
    let parsed: JSONValue

    do {
      parsed = try JSONValue.parse(data)
    } catch {
      throw FrameDecodeError(.badFrame, "Frame is not valid JSON")
    }

    guard case .object(let fields) = parsed else {
      throw FrameDecodeError(.badFrame, "Frame must be a JSON object")
    }

    guard fields["v"]?.intValue == sidecarProtocolVersion else {
      throw FrameDecodeError(.unsupportedVersion, "Frame version is not supported")
    }

    let reader = FieldReader(fields)

    switch try reader.string("type") {
    case "hello":
      return .hello(
        clientName: try reader.string("clientName"),
        clientVersion: try reader.string("clientVersion"),
        protocolVersion: try reader.int("protocolVersion"))
    case "ready":
      guard case .array(let items) = fields["capabilities"] else {
        throw FrameDecodeError(.badFrame, #"Field "capabilities" must be an array of strings"#)
      }
      let capabilities = items.compactMap(\.stringValue)
      guard capabilities.count == items.count else {
        throw FrameDecodeError(.badFrame, #"Field "capabilities" must be an array of strings"#)
      }
      return .ready(
        protocolVersion: try reader.int("protocolVersion"),
        sidecarVersion: try reader.string("sidecarVersion"),
        capabilities: capabilities)
    case "request":
      return .request(
        id: try reader.string("id"), channel: try reader.string("channel"),
        payload: try reader.value("payload"))
    case "event":
      return .event(
        id: try reader.string("id"), channel: try reader.string("channel"),
        payload: try reader.value("payload"))
    case "message":
      return .message(channel: try reader.string("channel"), payload: try reader.value("payload"))
    case "response":
      let id = try reader.string("id")
      switch fields["ok"] {
      case .bool(true): return .response(id: id, result: .ok(try reader.value("payload")))
      case .bool(false): return .response(id: id, result: .failure(try reader.error()))
      default: throw FrameDecodeError(.badFrame, #"Field "ok" must be a boolean"#)
      }
    case "subscribe":
      return .subscribe(id: try reader.string("id"), channel: try reader.string("channel"))
    case "subscribed":
      return .subscribed(id: try reader.string("id"))
    case "unsubscribe":
      return .unsubscribe(id: try reader.string("id"))
    case "ping":
      return .ping(nonce: try reader.string("nonce"))
    case "pong":
      return .pong(nonce: try reader.string("nonce"))
    case "error":
      let id = fields["id"] == nil ? nil : try reader.string("id")
      return .error(id: id, error: try reader.error())
    case let type:
      throw FrameDecodeError(.unknownFrame, "Unknown frame type \"\(type)\"")
    }
  }

  /// Decodes a frame from the text of a WebSocket message.
  public static func decode(_ text: String) throws(FrameDecodeError) -> Frame {
    try decode(Data(text.utf8))
  }

  /// The frame as a JSON object, with `v` and `type`.
  public var jsonValue: JSONValue {
    var fields: [String: JSONValue] = ["v": .number(Double(sidecarProtocolVersion)), "type": .string(type)]

    switch self {
    case .hello(let clientName, let clientVersion, let protocolVersion):
      fields["clientName"] = .string(clientName)
      fields["clientVersion"] = .string(clientVersion)
      fields["protocolVersion"] = .number(Double(protocolVersion))
    case .ready(let protocolVersion, let sidecarVersion, let capabilities):
      fields["protocolVersion"] = .number(Double(protocolVersion))
      fields["sidecarVersion"] = .string(sidecarVersion)
      fields["capabilities"] = .array(capabilities.map(JSONValue.string))
    case .request(let id, let channel, let payload), .event(let id, let channel, let payload):
      fields["id"] = .string(id)
      fields["channel"] = .string(channel)
      fields["payload"] = payload
    case .response(let id, .ok(let payload)):
      fields["id"] = .string(id)
      fields["ok"] = .bool(true)
      fields["payload"] = payload
    case .response(let id, .failure(let error)):
      fields["id"] = .string(id)
      fields["ok"] = .bool(false)
      fields["error"] = error.jsonValue
    case .message(let channel, let payload):
      fields["channel"] = .string(channel)
      fields["payload"] = payload
    case .subscribe(let id, let channel):
      fields["id"] = .string(id)
      fields["channel"] = .string(channel)
    case .subscribed(let id), .unsubscribe(let id):
      fields["id"] = .string(id)
    case .ping(let nonce), .pong(let nonce):
      fields["nonce"] = .string(nonce)
    case .error(let id, let error):
      if let id { fields["id"] = .string(id) }
      fields["error"] = error.jsonValue
    }

    return .object(fields)
  }

  /// The frame as the text of one WebSocket message.
  public func encoded() -> String {
    // A JSONValue built from strings, numbers and parsed JSON always serializes.
    let data = (try? jsonValue.serialized()) ?? Data()
    return String(decoding: data, as: UTF8.self)
  }
}

/// Reads the fields of a frame and reports a missing or wrong field as `bad-frame`.
struct FieldReader {
  let fields: [String: JSONValue]

  init(_ fields: [String: JSONValue]) { self.fields = fields }

  func string(_ key: String) throws(FrameDecodeError) -> String {
    guard let value = fields[key]?.stringValue else {
      throw FrameDecodeError(.badFrame, "Field \"\(key)\" must be a string")
    }
    return value
  }

  func int(_ key: String) throws(FrameDecodeError) -> Int {
    guard let value = fields[key]?.intValue else {
      throw FrameDecodeError(.badFrame, "Field \"\(key)\" must be an integer")
    }
    return value
  }

  func port(_ key: String) throws(FrameDecodeError) -> Int {
    let value = try int(key)
    guard (1...65535).contains(value) else {
      throw FrameDecodeError(.badFrame, "Field \"\(key)\" must be a port from 1 to 65535")
    }
    return value
  }

  func value(_ key: String) throws(FrameDecodeError) -> JSONValue {
    guard let value = fields[key] else {
      throw FrameDecodeError(.badFrame, "Field \"\(key)\" is missing")
    }
    return value
  }

  func error() throws(FrameDecodeError) -> ProtocolError {
    guard case .object(let members) = fields["error"] else {
      throw FrameDecodeError(.badFrame, #"Field "error" must be an object"#)
    }
    let reader = FieldReader(members)
    return ProtocolError(
      code: .init(rawValue: try reader.string("code")), message: try reader.string("message"),
      details: members["details"])
  }
}
