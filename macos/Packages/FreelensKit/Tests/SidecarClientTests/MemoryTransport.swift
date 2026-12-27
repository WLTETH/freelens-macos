/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation

@testable import SidecarClient

/// A control transport in memory. The test plays the sidecar: it reads what the
/// client sent from `sent` and answers with `deliver`.
actor MemoryTransport: ControlTransport {
  nonisolated let sent: AsyncStream<String>
  private let sentContinuation: AsyncStream<String>.Continuation
  private var inbox: [String] = []
  private var waiter: CheckedContinuation<String, Error>?
  private(set) var closeCode: Int?

  init() {
    (sent, sentContinuation) = AsyncStream<String>.makeStream()
  }

  func send(_ text: String) async throws {
    if let closeCode { throw SidecarClientError.closed(code: closeCode) }
    sentContinuation.yield(text)
  }

  func receive() async throws -> String {
    if !inbox.isEmpty { return inbox.removeFirst() }
    if let closeCode { throw SidecarClientError.closed(code: closeCode) }
    return try await withCheckedThrowingContinuation { waiter = $0 }
  }

  func close(code: Int) {
    guard closeCode == nil else { return }
    closeCode = code
    sentContinuation.finish()
    waiter?.resume(throwing: SidecarClientError.closed(code: code))
    waiter = nil
  }

  /// The sidecar sends `text`.
  func deliver(_ text: String) {
    if let waiter {
      self.waiter = nil
      waiter.resume(returning: text)
    } else {
      inbox.append(text)
    }
  }

  func deliver(fixture name: String) throws {
    deliver(try Fixtures.text(name))
  }
}

/// Reads the frames the client sent, in order.
struct SentFrames {
  private var iterator: AsyncStream<String>.AsyncIterator

  init(_ transport: MemoryTransport) {
    iterator = transport.sent.makeAsyncIterator()
  }

  mutating func next() async throws -> Frame {
    guard let text = await iterator.next() else {
      throw SidecarClientError.closed(code: nil)
    }
    return try Frame.decode(text)
  }
}
