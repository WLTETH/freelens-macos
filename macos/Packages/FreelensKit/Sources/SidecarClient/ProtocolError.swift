/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

/// An error as the sidecar protocol carries it (`macos/contract/protocol.md`, "Errors").
public struct ProtocolError: Error, Sendable, Hashable, CustomStringConvertible {
  /// An error code. Codes this version does not know are kept as they are.
  public struct Code: RawRepresentable, Sendable, Hashable, ExpressibleByStringLiteral,
    CustomStringConvertible
  {
    public let rawValue: String

    public init(rawValue: String) { self.rawValue = rawValue }
    public init(stringLiteral value: String) { self.rawValue = value }

    public var description: String { rawValue }

    public static let badFrame: Code = "bad-frame"
    public static let unknownFrame: Code = "unknown-frame"
    public static let unsupportedVersion: Code = "unsupported-version"
    public static let channelNotFound: Code = "channel-not-found"
    public static let handlerFailed: Code = "handler-failed"
    public static let duplicateID: Code = "duplicate-id"
    public static let unauthorized: Code = "unauthorized"
  }

  public var code: Code
  /// A message that is safe to show.
  public var message: String
  public var details: JSONValue?

  public init(code: Code, message: String, details: JSONValue? = nil) {
    self.code = code
    self.message = message
    self.details = details
  }

  public var description: String { "\(code): \(message)" }

  var jsonValue: JSONValue {
    var members: [String: JSONValue] = ["code": .string(code.rawValue), "message": .string(message)]
    if let details { members["details"] = details }
    return .object(members)
  }
}

/// A frame or a pipe handshake that does not follow the protocol.
public struct FrameDecodeError: Error, Sendable, Hashable, CustomStringConvertible {
  public let code: ProtocolError.Code
  public let message: String

  public init(_ code: ProtocolError.Code, _ message: String) {
    self.code = code
    self.message = message
  }

  public var description: String { "\(code): \(message)" }
}
