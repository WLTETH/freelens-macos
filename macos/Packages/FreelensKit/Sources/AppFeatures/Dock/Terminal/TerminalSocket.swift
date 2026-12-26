/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation
import os

/// The web socket of one shell session.
protocol TerminalSocket: Sendable {
  func send(_ text: String)
  func receive() async throws -> String
  /// Closes with 1000, which makes main end the shell.
  func close()
  /// Whether the other side closed with 1000.
  var closedNormally: Bool { get }
}

struct URLSessionTerminalSocket: TerminalSocket {
  let task: URLSessionWebSocketTask

  init(session: URLSession, request: URLRequest) {
    task = session.webSocketTask(with: request)
    task.maximumMessageSize = 16 * 1024 * 1024
    task.resume()
  }

  // A failure also ends `receive`, which handles it.
  func send(_ text: String) { task.send(.string(text)) { _ in } }

  func receive() async throws -> String {
    switch try await task.receive() {
    case .string(let text): text
    case .data(let data): String(decoding: data, as: UTF8.self)
    @unknown default: ""
    }
  }

  func close() { task.cancel(with: .normalClosure, reason: nil) }

  var closedNormally: Bool { task.closeCode == .normalClosure }
}
