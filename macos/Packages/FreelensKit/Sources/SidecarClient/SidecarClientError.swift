/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation

/// Why the client could not reach the sidecar, or lost it.
public enum SidecarClientError: Error, Sendable, Hashable {
  /// The sidecar answered the upgrade with HTTP 401: a missing or wrong token.
  case unauthorized
  /// The sidecar answered the upgrade with HTTP 403: the address is not loopback.
  case forbidden
  /// The upgrade failed with another HTTP status, or without one.
  case connectionFailed(status: Int?)
  /// The sidecar did not answer `hello` with a usable `ready`.
  case handshakeFailed(String)
  /// The sidecar speaks a protocol version this client does not know.
  case unsupportedVersion(Int)
  /// The socket closed. `code` is the WebSocket close code, when one was received.
  case closed(code: Int?)
  /// A step did not finish in time.
  case timeout
  /// The sidecar process could not start.
  case launchFailed(String)
  /// The sidecar process exited. `status` is the raw `waitpid` status.
  case sidecarExited(status: Int32)
  /// A proxy path that does not start with one `/`, or that names another server.
  case invalidProxyPath(String)
  /// The sidecar wrote a pipe handshake that does not follow the protocol.
  case invalidHandshake(FrameDecodeError)
  /// Another Freelens, such as the Electron app, uses the data of the sidecar. The
  /// sidecar exited with `alreadyRunningExitCode`; starting it again does not help.
  case alreadyRunning
}

extension SidecarClientError {
  /// The exit code of a sidecar that found the lock of its data held by another Freelens.
  /// `sidecarAlreadyRunningExitCode` of the sidecar has the same value.
  public static let alreadyRunningExitCode: Int32 = 75
}

/// A WebSocket carrying text frames. The control channel uses it, so that tests can
/// put an in-memory transport in its place.
public protocol ControlTransport: Sendable {
  func send(_ text: String) async throws
  /// The next text message. Throws `SidecarClientError.closed` once the socket is closed.
  func receive() async throws -> String
  func close(code: Int) async
}
