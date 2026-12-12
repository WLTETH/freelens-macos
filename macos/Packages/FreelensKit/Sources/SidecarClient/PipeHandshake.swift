/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation

/// The line of JSON that the sidecar writes to file descriptor 3 when it is ready
/// (`handshake-pipe.json`). It holds secrets: its description leaves out the tokens.
public struct PipeHandshake: Sendable, Hashable {
  public struct Control: Sendable, Hashable {
    public let host: String
    public let port: Int
    public let token: String
  }

  public struct Proxy: Sendable, Hashable {
    public let port: Int
    public let token: String
    /// Lowercase hex SHA-256 of the DER proxy certificate.
    public let certificateSha256: String
  }

  public static let loopbackHost = "127.0.0.1"

  public let protocolVersion: Int
  public let control: Control
  public let proxy: Proxy

  /// The URL of the control channel, always on the loopback address.
  public var controlURL: URL {
    URL(string: "ws://\(Self.loopbackHost):\(control.port)/")!
  }

  /// Decodes the handshake with the same checks as `decodePipeHandshake` of the
  /// TypeScript side.
  public static func decode(_ data: Data) throws(FrameDecodeError) -> PipeHandshake {
    let parsed: JSONValue

    do {
      parsed = try JSONValue.parse(data)
    } catch {
      throw FrameDecodeError(.badFrame, "Handshake is not valid JSON")
    }

    guard case .object(let fields) = parsed, fields["type"] == .string("sidecar-ready") else {
      throw FrameDecodeError(.badFrame, "Handshake must be a sidecar-ready object")
    }

    guard try FieldReader(fields).int("protocolVersion") == sidecarProtocolVersion else {
      throw FrameDecodeError(.unsupportedVersion, "Handshake version is not supported")
    }

    guard case .object(let controlFields) = fields["control"],
      controlFields["host"] == .string(loopbackHost)
    else {
      throw FrameDecodeError(.badFrame, "Control host must be 127.0.0.1")
    }

    let control = FieldReader(controlFields)
    let controlPort = try control.port("port")
    let controlToken = try control.string("token")

    guard isBase64URLToken(controlToken) else {
      throw FrameDecodeError(.badFrame, "Control token must be at least 43 base64url characters")
    }

    guard case .object(let proxyFields) = fields["proxy"] else {
      throw FrameDecodeError(.badFrame, #"Field "proxy" must be an object"#)
    }

    let proxy = FieldReader(proxyFields)
    let proxyPort = try proxy.port("port")
    let proxyToken = try proxy.string("token")
    let certificateSha256 = try proxy.string("certificateSha256")

    guard isLowercaseSha256Hex(certificateSha256) else {
      throw FrameDecodeError(.badFrame, "certificateSha256 must be 64 hex characters")
    }

    return PipeHandshake(
      protocolVersion: sidecarProtocolVersion,
      control: Control(host: loopbackHost, port: controlPort, token: controlToken),
      proxy: Proxy(port: proxyPort, token: proxyToken, certificateSha256: certificateSha256))
  }

  /// At least 43 characters of `A-Z a-z 0-9 _ -`: 32 bytes of base64url without padding.
  static func isBase64URLToken(_ token: String) -> Bool {
    token.utf8.count >= 43
      && token.utf8.allSatisfy { byte in
        switch byte {
        case UInt8(ascii: "A")...UInt8(ascii: "Z"), UInt8(ascii: "a")...UInt8(ascii: "z"),
          UInt8(ascii: "0")...UInt8(ascii: "9"), UInt8(ascii: "_"), UInt8(ascii: "-"):
          true
        default: false
        }
      }
  }

  static func isLowercaseSha256Hex(_ value: String) -> Bool {
    value.utf8.count == 64
      && value.utf8.allSatisfy { byte in
        (UInt8(ascii: "0")...UInt8(ascii: "9")).contains(byte)
          || (UInt8(ascii: "a")...UInt8(ascii: "f")).contains(byte)
      }
  }
}

extension PipeHandshake: CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
  public var description: String {
    "PipeHandshake(protocolVersion: \(protocolVersion), control: \(control.host):\(control.port), "
      + "proxy port: \(proxy.port), certificateSha256: \(proxy.certificateSha256))"
  }

  public var debugDescription: String { description }

  public var customMirror: Mirror {
    Mirror(self, children: ["description": description], displayStyle: .struct)
  }
}

extension PipeHandshake.Control: CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
  public var description: String { "Control(\(host):\(port))" }
  public var debugDescription: String { description }
  public var customMirror: Mirror { Mirror(self, children: ["description": description]) }
}

extension PipeHandshake.Proxy: CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
  public var description: String { "Proxy(port: \(port), certificateSha256: \(certificateSha256))" }
  public var debugDescription: String { description }
  public var customMirror: Mirror { Mirror(self, children: ["description": description]) }
}
