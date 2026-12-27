/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import CryptoKit
import Foundation
import Network
import Synchronization

/// A WebSocket server on 127.0.0.1 that plays the sidecar for the transport tests. It
/// does the HTTP upgrade and the framing itself, so that it can answer the upgrade with
/// any status, as the real sidecar answers a wrong token with 401.
final class MockSidecarServer: Sendable {
  typealias TextHandler = @Sendable (MockSidecarConnection, String) -> Void

  let token: String
  /// When set, every upgrade gets this HTTP status instead of the token check.
  let forcedStatus: Int?
  /// The `Authorization` header of each upgrade request, in order.
  let authorizations = Mutex<[String?]>([])

  private let listener: NWListener
  private let queue = DispatchQueue(label: "MockSidecarServer")
  private let onText: TextHandler
  private let connections = Mutex<[MockSidecarConnection]>([])

  init(token: String, forcedStatus: Int? = nil, onText: @escaping TextHandler) throws {
    self.token = token
    self.forcedStatus = forcedStatus
    self.onText = onText

    let parameters = NWParameters.tcp
    parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
    listener = try NWListener(using: parameters)
  }

  /// Starts listening and returns the port.
  func start() async throws -> Int {
    listener.newConnectionHandler = { [self] connection in
      let peer = MockSidecarConnection(connection: connection, server: self, queue: queue)
      connections.withLock { $0.append(peer) }
      peer.start()
    }

    try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
      let resumed = Mutex(false)
      listener.stateUpdateHandler = { state in
        let first = resumed.withLock { done in
          defer { done = true }
          return !done
        }
        guard first else { return }
        switch state {
        case .ready: continuation.resume()
        case .failed(let error): continuation.resume(throwing: error)
        default: resumed.withLock { $0 = false }
        }
      }
      listener.start(queue: queue)
    }

    return Int(listener.port!.rawValue)
  }

  func stop() {
    listener.cancel()
    for connection in connections.withLock({ $0 }) { connection.cancel() }
  }

  fileprivate func upgradeStatus(authorization: String?) -> Int {
    authorizations.withLock { $0.append(authorization) }
    if let forcedStatus { return forcedStatus }
    return authorization == "Bearer \(token)" ? 101 : 401
  }

  fileprivate func received(_ text: String, on connection: MockSidecarConnection) {
    onText(connection, text)
  }
}

final class MockSidecarConnection: @unchecked Sendable {
  // Every member below is used on `queue` only.
  private let connection: NWConnection
  private let queue: DispatchQueue
  private unowned let server: MockSidecarServer
  private var buffer: [UInt8] = []
  private var upgraded = false

  fileprivate init(connection: NWConnection, server: MockSidecarServer, queue: DispatchQueue) {
    self.connection = connection
    self.server = server
    self.queue = queue
  }

  fileprivate func start() {
    connection.start(queue: queue)
    receive()
  }

  func cancel() {
    queue.async { self.connection.cancel() }
  }

  /// Sends a text frame.
  func send(_ text: String) {
    queue.async { self.write(opcode: 0x1, payload: Array(text.utf8)) }
  }

  /// Sends a close frame with `code` and then closes the socket.
  func close(code: Int) {
    queue.async {
      self.write(opcode: 0x8, payload: [UInt8(code >> 8), UInt8(code & 0xFF)]) { [connection = self.connection] in
        connection.cancel()
      }
    }
  }

  private func receive() {
    connection.receive(minimumIncompleteLength: 1, maximumLength: 1 << 16) { [self] data, _, isComplete, error in
      if let data { buffer.append(contentsOf: data) }
      upgraded ? readFrames() : readUpgrade()
      if !isComplete, error == nil { receive() }
    }
  }

  private func readUpgrade() {
    let separator: [UInt8] = Array("\r\n\r\n".utf8)
    guard let end = buffer.firstRange(of: separator) else { return }

    let head = String(decoding: buffer[..<end.lowerBound], as: UTF8.self)
    buffer.removeSubrange(..<end.upperBound)

    var headers: [String: String] = [:]
    for line in head.components(separatedBy: "\r\n").dropFirst() {
      guard let colon = line.firstIndex(of: ":") else { continue }
      headers[line[..<colon].lowercased()] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
    }

    let status = server.upgradeStatus(authorization: headers["authorization"])
    guard status == 101, let key = headers["sec-websocket-key"] else {
      let reason = status == 401 ? "Unauthorized" : "Refused"
      let response = "HTTP/1.1 \(status) \(reason)\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
      connection.send(
        content: Data(response.utf8),
        completion: .contentProcessed { [connection] _ in
          connection.cancel()
        })
      return
    }

    let digest = Insecure.SHA1.hash(data: Data((key + "258EAFA5-E914-47DA-95CA-C5AB0DC85B11").utf8))
    let response =
      "HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\n"
      + "Sec-WebSocket-Accept: \(Data(digest).base64EncodedString())\r\n\r\n"
    connection.send(content: Data(response.utf8), completion: .idempotent)
    upgraded = true
    readFrames()
  }

  private func readFrames() {
    while buffer.count >= 2 {
      let opcode = buffer[0] & 0x0F
      let masked = buffer[1] & 0x80 != 0
      var length = Int(buffer[1] & 0x7F)
      var offset = 2

      if length == 126 {
        guard buffer.count >= 4 else { return }
        length = Int(buffer[2]) << 8 | Int(buffer[3])
        offset = 4
      } else if length == 127 {
        guard buffer.count >= 10 else { return }
        length = buffer[2..<10].reduce(0) { $0 << 8 | Int($1) }
        offset = 10
      }

      let mask = masked ? Array(buffer[offset..<min(offset + 4, buffer.count)]) : []
      if masked { offset += 4 }
      guard buffer.count >= offset + length else { return }

      var payload = Array(buffer[offset..<offset + length])
      if masked {
        for index in payload.indices { payload[index] ^= mask[index % 4] }
      }
      buffer.removeSubrange(..<(offset + length))

      switch opcode {
      case 0x1: server.received(String(decoding: payload, as: UTF8.self), on: self)
      case 0x8: write(opcode: 0x8, payload: Array(payload.prefix(2))) { [connection] in connection.cancel() }
      case 0x9: write(opcode: 0xA, payload: payload)
      default: break
      }
    }
  }

  private func write(opcode: UInt8, payload: [UInt8], then: (@Sendable () -> Void)? = nil) {
    var frame: [UInt8] = [0x80 | opcode]
    if payload.count < 126 {
      frame.append(UInt8(payload.count))
    } else if payload.count < 1 << 16 {
      frame += [126, UInt8(payload.count >> 8), UInt8(payload.count & 0xFF)]
    } else {
      frame.append(127)
      frame += (0..<8).reversed().map { UInt8((payload.count >> ($0 * 8)) & 0xFF) }
    }
    frame += payload
    connection.send(content: Data(frame), completion: .contentProcessed { _ in then?() })
  }
}
