/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import CryptoKit
import Foundation
import Network
import SidecarClient
import Synchronization
import Testing

@testable import AppFeatures

/// A web socket server that answers the upgrade itself, so that a test sees the request line and the
/// headers that URLSession sends. It greets with `greeting`, and records the text frames of the client.
private final class StubShellServer: Sendable {
  private struct State {
    var head = ""
    var frames: [String] = []
    var buffer = Data()
    var isUpgraded = false
    var connection: NWConnection?
  }

  private let listener: NWListener
  private let state = Mutex(State())
  private let greeting: [String]

  var head: String { state.withLock { $0.head } }
  var frames: [String] { state.withLock { $0.frames } }
  var port: Int { Int(listener.port?.rawValue ?? 0) }

  init(greeting: [String]) async throws {
    self.greeting = greeting
    listener = try NWListener(using: .tcp, on: .any)
    listener.newConnectionHandler = { [weak self] connection in
      self?.state.withLock { $0.connection = connection }
      connection.start(queue: .global())
      self?.read(connection)
    }
    await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
      listener.stateUpdateHandler = { [listener] state in
        if case .ready = state {
          listener.stateUpdateHandler = nil
          continuation.resume()
        }
      }
      listener.start(queue: .global())
    }
  }

  func stop() {
    state.withLock { $0.connection }?.cancel()
    listener.cancel()
  }

  private func read(_ connection: NWConnection) {
    connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, isComplete, error in
      guard let self, let data, error == nil else { return }
      self.consume(data, connection)
      if !isComplete { self.read(connection) }
    }
  }

  private func consume(_ data: Data, _ connection: NWConnection) {
    let replies: [Data] = state.withLock { state in
      state.buffer.append(data)
      var replies: [Data] = []
      if !state.isUpgraded {
        guard let end = state.buffer.range(of: Data("\r\n\r\n".utf8)) else { return [] }
        state.head = String(decoding: state.buffer[..<end.lowerBound], as: UTF8.self)
        state.buffer = Data(state.buffer[end.upperBound...])
        state.isUpgraded = true
        let key = state.head.split(separator: "\r\n").first { $0.lowercased().hasPrefix("sec-websocket-key:") }
          .map { $0.split(separator: ":")[1].trimmingCharacters(in: .whitespaces) } ?? ""
        let digest = Insecure.SHA1.hash(data: Data((key + "258EAFA5-E914-47DA-95CA-C5AB0DC85B11").utf8))
        let accept = Data(digest).base64EncodedString()
        replies.append(
          Data(
            "HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Accept: \(accept)\r\n\r\n"
              .utf8))
        for text in greeting { replies.append(Data([0x81, UInt8(text.utf8.count)]) + Data(text.utf8)) }
      }
      // Client frames are masked, and short in these tests.
      while state.buffer.count >= 6 {
        let bytes = [UInt8](state.buffer)
        let length = Int(bytes[1] & 0x7f)
        guard length < 126, bytes.count >= 6 + length else { break }
        let mask = bytes[2..<6]
        let payload = bytes[6..<(6 + length)].enumerated().map { $1 ^ mask[2 + $0 % 4] }
        if bytes[0] & 0x0f == 1 { state.frames.append(String(decoding: payload, as: UTF8.self)) }
        state.buffer = Data(bytes[(6 + length)...])
      }
      return replies
    }
    for reply in replies { connection.send(content: reply, completion: .idempotent) }
  }
}

private func proxy(port: Int) throws -> ProxyClient {
  let json = """
    {"type":"sidecar-ready","protocolVersion":1,\
    "control":{"host":"127.0.0.1","port":1,"token":"\(String(repeating: "a", count: 43))"},\
    "proxy":{"port":\(port),"token":"proxy-token","certificateSha256":"\(String(repeating: "0", count: 64))"}}
    """
  return ProxyClient(handshake: try PipeHandshake.decode(Data(json.utf8)))
}

@MainActor
private final class Screen {
  var text = ""
}

private func waitForShell(_ condition: @MainActor () -> Bool) async {
  for _ in 0..<1000 {
    if await condition() { return }
    try? await Task.sleep(for: .milliseconds(10))
  }
  Issue.record("Timed out")
}

@MainActor
@Suite struct TerminalSocketTests {
  @Test func aLocalShellReachesTheProxyWithTheClusterAndTheTokens() async throws {
    let server = try await StubShellServer(greeting: [
      #"{"type":"status","data":{"message":"Starting shell ...","level":"info"}}"#,
      #"{"type":"stdout","data":"prompt$ "}"#,
    ])
    defer { server.stop() }
    let proxy = try proxy(port: server.port)
    let screen = Screen()
    let channel = TerminalChannel {
      var request = try TerminalQuery.request(
        proxy: proxy, clusterId: "c1", items: TerminalQuery.items(tabId: "tab 1"), token: "a+b/c=")
      // The stub has no TLS.
      request.url = URL(string: request.url!.absoluteString.replacingOccurrences(of: "wss://", with: "ws://"))
      return URLSessionTerminalSocket(session: .shared, request: request)
    }
    channel.write = { screen.text += $0 }
    channel.resize(cols: 100, rows: 30)
    channel.connect()
    defer { channel.destroy() }

    await waitForShell { screen.text.hasSuffix("prompt$ ") }
    #expect(server.head.hasPrefix("GET /api?id=tab%201&shellToken=a%2Bb%2Fc%3D HTTP/1.1"))
    #expect(server.head.contains("Host: c1.renderer.freelens.app\r\n"))
    #expect(server.head.contains("Authorization: Bearer proxy-token"))
    #expect(!server.head.contains("\r\nOrigin:"))

    channel.input("ls\r")
    await waitForShell { server.frames.count >= 3 }
    // The size twice, as `TerminalApi`: the one reported before the socket, and the one on open.
    let size = #"{"data":{"height":30,"width":100},"type":"resize"}"#
    #expect(server.frames == [size, size, #"{"data":"ls\r","type":"stdin"}"#])
  }
}
