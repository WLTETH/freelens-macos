/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation
import os

/// The protocol of one shell (`TerminalApi` and the event handlers of `Terminal`): the status lines,
/// the messages, the queue until the shell is ready, the pings and the reconnect.
///
/// Nothing here logs a request or an error: they carry the shell token.
@MainActor
final class TerminalChannel {
  static let eraseLine = "\u{1b}[2K\r"
  private static let logger = Logger(subsystem: "app.freelens", category: "Terminal")

  /// Writes to the screen.
  var write: (String) -> Void = { _ in }
  /// Clears the screen and the scrollback.
  var clear: () -> Void = {}
  /// The other side ended the session cleanly.
  var closed: () -> Void = {}

  /// Makes a socket with a fresh one-time token.
  private let open: () async throws -> any TerminalSocket
  private let sleep: @Sendable (Duration) async throws -> Void
  private var socket: (any TerminalSocket)?
  private var connection: Task<Void, Never>?
  private var pinger: Task<Void, Never>?
  private var pending: [String] = []
  private var size: (cols: Int, rows: Int)?
  private var lastSize: (cols: Int, rows: Int)?
  private var isFirstReady = true
  private var hasStickyStatus = false
  private(set) var isReady = false

  init(
    open: @escaping () async throws -> any TerminalSocket,
    sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
  ) {
    self.open = open
    self.sleep = sleep
  }

  func connect() {
    connection?.cancel()
    if socket == nil { status("Connecting ...", isError: false) }
    connection = Task { [weak self] in
      // A clean close ends the loop. Anything else, a refused upgrade included, tries again after
      // 10 seconds, as `reconnectDelay` of `WebSocketApi`, with a new token.
      while !Task.isCancelled {
        guard let self, await self.run() else { return }
        do { try await self.sleep(.seconds(10)) } catch { return }
      }
    }
    if pinger == nil {
      pinger = Task { [weak self, sleep] in
        while !Task.isCancelled {
          do { try await sleep(.seconds(30)) } catch { return }
          self?.socket?.send(#"{"type":"ping"}"#)
        }
      }
    }
  }

  /// One connection. `true` to connect again.
  private func run() async -> Bool {
    let socket: any TerminalSocket
    do {
      socket = try await open()
    } catch {
      Self.logger.warning("Could not open a shell: \((error as NSError).code, privacy: .public)")
      return !Task.isCancelled
    }
    guard !Task.isCancelled else {
      socket.close()
      return false
    }
    self.socket?.close()
    self.socket = socket
    // The session on the other side knows no size yet.
    let placeholder = lastSize ?? (cols: 120, rows: 80)
    size = nil
    resize(cols: placeholder.cols, rows: placeholder.rows)
    do {
      while true {
        let text = try await socket.receive()
        if Task.isCancelled { return false }
        handle(text)
      }
    } catch {
      if Task.isCancelled { return false }
      isReady = false
      if socket.closedNormally {
        closed()
        return false
      }
      Self.logger.info("The shell connection broke: \((error as NSError).code, privacy: .public)")
      return true
    }
  }

  /// Ends the shell.
  func destroy() {
    connection?.cancel()
    pinger?.cancel()
    pinger = nil
    socket?.close()
    socket = nil
    pending = []
    isReady = false
  }

  /// Input of the user. It is dropped until the shell is ready.
  func input(_ data: String) {
    guard isReady else { return }
    send(["type": "stdin", "data": data])
  }

  func resize(cols: Int, rows: Int) {
    guard cols > 0, rows > 0 else { return }
    lastSize = (cols, rows)
    if let size, size == (cols, rows) { return }
    send(["type": "resize", "data": ["width": cols, "height": rows]])
    size = (cols, rows)
  }

  /// Main reads the socket only once the shell exists, so everything waits until then.
  private func send(_ message: [String: Any]) {
    guard let data = try? JSONSerialization.data(withJSONObject: message, options: [.sortedKeys]) else { return }
    let text = String(decoding: data, as: UTF8.self)
    if isReady, let socket {
      socket.send(text)
    } else {
      pending.append(text)
    }
  }

  private func ready() {
    guard !isReady else { return }
    isReady = true
    // The transient status line is erased before the prompt. Only the first connection clears, so that
    // a reconnect keeps the history, and reported errors stay above the prompt.
    let shouldClear = isFirstReady && !hasStickyStatus
    isFirstReady = false
    write(Self.eraseLine)
    if shouldClear { clear() }
    let queued = pending
    pending = []
    for text in queued { socket?.send(text) }
  }

  private func handle(_ text: String) {
    guard let message = (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any],
      let type = message["type"] as? String
    else {
      Self.logger.error("Could not read a shell message")
      return
    }
    switch type {
    case "stdout":
      ready()
      write(message["data"] as? String ?? "")
    case "status":
      // Never a reason to be ready: the shell process does not exist yet.
      guard let data = message["data"] as? [String: Any], let line = data["message"] as? String else { return }
      status(line, isError: data["level"] as? String == "error")
    case "connected":
      ready()
    default:
      Self.logger.warning("Unknown shell message")
    }
  }

  /// A status line: an information is overwritten by the next one, an error stays.
  private func status(_ message: String, isError: Bool) {
    if isError { hasStickyStatus = true }
    let color = isError ? "\u{1b}[31m" : "\u{1b}[90m"
    write("\(Self.eraseLine)\(color)\(message)\u{1b}[0m\(isError ? "\r\n" : "")")
  }
}
