/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation
import os

/// The app side of the control channel: `hello` and `ready`, requests, messages,
/// subscriptions and pings over one `ControlTransport`.
public actor ControlChannel {
  public struct ClientInfo: Sendable, Hashable {
    public var name: String
    public var version: String

    public init(name: String, version: String) {
      self.name = name
      self.version = version
    }
  }

  /// What the sidecar said in `ready`.
  public struct ReadyInfo: Sendable, Hashable {
    public let protocolVersion: Int
    public let sidecarVersion: String
    public let capabilities: [String]
  }

  private enum Pending {
    case request(CheckedContinuation<JSONValue, Error>)
    case subscribe(CheckedContinuation<Void, Error>, channel: String)
  }

  private static let logger = Logger(subsystem: "app.freelens.SidecarClient", category: "ControlChannel")

  public nonisolated let ready: ReadyInfo

  private let transport: any ControlTransport
  private let outbox: AsyncStream<String>.Continuation
  private var pending: [String: Pending] = [:]
  private var subscriptions: [String: AsyncThrowingStream<JSONValue, Error>.Continuation] = [:]
  private var pings: [String: CheckedContinuation<Void, Error>] = [:]
  private var closeWaiters: [CheckedContinuation<SidecarClientError, Never>] = []
  private var closeReason: SidecarClientError?
  private var nextRequest = 1
  private var nextSubscription = 1
  private var nextPing = 1

  private init(transport: any ControlTransport, ready: ReadyInfo) {
    self.transport = transport
    self.ready = ready

    let (stream, continuation) = AsyncStream<String>.makeStream()
    outbox = continuation

    Task { [weak self] in await self?.runWriter(stream) }
    Task { [weak self] in await self?.runReader() }
  }

  /// Sends `hello` on an open transport and waits for `ready`.
  public static func open(
    transport: any ControlTransport, client: ClientInfo, readyTimeout: Duration = .seconds(10)
  ) async throws -> ControlChannel {
    do {
      let ready = try await withDeadline(readyTimeout) {
        let hello = Frame.hello(
          clientName: client.name, clientVersion: client.version, protocolVersion: sidecarProtocolVersion)
        let text: String

        do {
          try await transport.send(hello.encoded())
          text = try await transport.receive()
        } catch SidecarClientError.closed(code: CloseCode.unsupportedVersion) {
          // The sidecar refused the version of this client.
          throw SidecarClientError.unsupportedVersion(sidecarProtocolVersion)
        }

        guard case .ready(let version, let sidecarVersion, let capabilities) = try? Frame.decode(text) else {
          throw SidecarClientError.handshakeFailed("The first frame of the sidecar is not ready")
        }

        guard version == sidecarProtocolVersion else {
          throw SidecarClientError.unsupportedVersion(version)
        }

        return ReadyInfo(protocolVersion: version, sidecarVersion: sidecarVersion, capabilities: capabilities)
      }

      return ControlChannel(transport: transport, ready: ready)
    } catch {
      await transport.close(code: CloseCode.normal)
      throw error
    }
  }

  /// Sends a request to a request channel and returns the payload of the response.
  /// Throws `ProtocolError` when the sidecar answers with `ok: false`.
  public func request(_ channel: String, payload: JSONValue = .null) async throws -> JSONValue {
    if let closeReason { throw closeReason }

    let id = "r-\(nextRequest)"
    nextRequest += 1

    return try await withTaskCancellationHandler {
      try await withCheckedThrowingContinuation { continuation in
        pending[id] = .request(continuation)
        outbox.yield(Frame.request(id: id, channel: channel, payload: payload).encoded())
      }
    } onCancel: {
      Task { await self.fail(id, with: CancellationError()) }
    }
  }

  /// Sends a message to a message channel. The sidecar does not answer it.
  public func send(message channel: String, payload: JSONValue = .null) throws {
    if let closeReason { throw closeReason }
    outbox.yield(Frame.message(channel: channel, payload: payload).encoded())
  }

  /// Subscribes to a message channel of the sidecar. Returns once the sidecar sent
  /// `subscribed`; throws `ProtocolError` when it sent `error` with the same `id`.
  /// Ending the iteration of the subscription sends `unsubscribe`.
  public func subscribe(_ channel: String) async throws -> SidecarSubscription {
    if let closeReason { throw closeReason }

    let id = "s-\(nextSubscription)"
    nextSubscription += 1

    let (stream, continuation) = AsyncThrowingStream<JSONValue, Error>.makeStream(
      bufferingPolicy: .unbounded)
    subscriptions[id] = continuation
    continuation.onTermination = { [weak self] _ in
      Task { await self?.unsubscribe(id) }
    }

    try await withTaskCancellationHandler {
      try await withCheckedThrowingContinuation { (pendingSubscribe: CheckedContinuation<Void, Error>) in
        pending[id] = .subscribe(pendingSubscribe, channel: channel)
        outbox.yield(Frame.subscribe(id: id, channel: channel).encoded())
      }
    } onCancel: {
      Task { await self.fail(id, with: CancellationError()) }
    }

    return SidecarSubscription(id: id, channel: channel, stream: stream)
  }

  /// Sends `ping` and waits for the `pong` with the same nonce.
  public func ping(timeout: Duration = .seconds(5)) async throws {
    if let closeReason { throw closeReason }

    let nonce = "p-\(nextPing)"
    nextPing += 1

    do {
      try await withDeadline(timeout) {
        try await self.awaitPong(nonce)
      }
    } catch {
      pings.removeValue(forKey: nonce)?.resume(throwing: error)
      throw error
    }
  }

  /// Closes the channel with code 1000.
  public func close() async {
    finish(with: .closed(code: CloseCode.normal))
    await transport.close(code: CloseCode.normal)
  }

  /// Waits until the channel is closed, and returns why.
  public func waitUntilClosed() async -> SidecarClientError {
    if let closeReason { return closeReason }
    return await withCheckedContinuation { closeWaiters.append($0) }
  }

  public var isClosed: Bool { closeReason != nil }

  private func awaitPong(_ nonce: String) async throws {
    try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
      if let closeReason {
        continuation.resume(throwing: closeReason)
        return
      }
      pings[nonce] = continuation
      outbox.yield(Frame.ping(nonce: nonce).encoded())
    }
  }

  private func unsubscribe(_ id: String) {
    guard subscriptions.removeValue(forKey: id) != nil else { return }

    if case .subscribe(let continuation, _) = pending.removeValue(forKey: id) {
      continuation.resume(throwing: CancellationError())
    }

    if closeReason == nil {
      outbox.yield(Frame.unsubscribe(id: id).encoded())
    }
  }

  private func fail(_ id: String, with error: Error) {
    switch pending.removeValue(forKey: id) {
    case .request(let continuation):
      continuation.resume(throwing: error)
    case .subscribe(let continuation, _):
      continuation.resume(throwing: error)
      if subscriptions.removeValue(forKey: id) != nil, closeReason == nil {
        // The sidecar may still subscribe; tell it the app no longer wants the events.
        outbox.yield(Frame.unsubscribe(id: id).encoded())
      }
    case nil:
      break
    }
  }

  private func runWriter(_ stream: AsyncStream<String>) async {
    for await text in stream {
      do {
        try await transport.send(text)
      } catch {
        finish(with: error as? SidecarClientError ?? .closed(code: nil))
        return
      }
    }
  }

  private func runReader() async {
    while closeReason == nil {
      let text: String

      do {
        text = try await transport.receive()
      } catch {
        finish(with: error as? SidecarClientError ?? .closed(code: nil))
        return
      }

      handle(text)
    }
  }

  private func handle(_ text: String) {
    let frame: Frame

    do {
      frame = try Frame.decode(text)
    } catch {
      // The app cannot answer the sidecar with an error frame; drop the frame.
      Self.logger.error("Dropped an invalid frame from the sidecar: \(error.description, privacy: .public)")
      return
    }

    switch frame {
    case .response(let id, let result):
      guard case .request(let continuation) = pending[id] else { return }
      pending[id] = nil
      switch result {
      case .ok(let payload): continuation.resume(returning: payload)
      case .failure(let error): continuation.resume(throwing: error)
      }

    case .subscribed(let id):
      guard case .subscribe(let continuation, _) = pending[id] else { return }
      pending[id] = nil
      continuation.resume()

    case .event(let id, _, let payload):
      subscriptions[id]?.yield(payload)

    case .error(let id?, let error):
      guard let entry = pending.removeValue(forKey: id) else { return }
      switch entry {
      case .request(let continuation): continuation.resume(throwing: error)
      case .subscribe(let continuation, _):
        subscriptions.removeValue(forKey: id)?.finish(throwing: error)
        continuation.resume(throwing: error)
      }

    case .error(nil, let error):
      Self.logger.error("The sidecar reported an error: \(error.description, privacy: .public)")

    case .ping(let nonce):
      outbox.yield(Frame.pong(nonce: nonce).encoded())

    case .pong(let nonce):
      pings.removeValue(forKey: nonce)?.resume()

    case .hello, .ready, .request, .message, .subscribe, .unsubscribe:
      Self.logger.error("Dropped a \(frame.type, privacy: .public) frame sent in the wrong direction")
    }
  }

  private func finish(with reason: SidecarClientError) {
    guard closeReason == nil else { return }
    closeReason = reason
    outbox.finish()

    let entries = pending
    pending = [:]
    for entry in entries.values {
      switch entry {
      case .request(let continuation): continuation.resume(throwing: reason)
      case .subscribe(let continuation, _): continuation.resume(throwing: reason)
      }
    }

    let streams = subscriptions
    subscriptions = [:]
    for stream in streams.values { stream.finish(throwing: reason) }

    let waitingPings = pings
    pings = [:]
    for ping in waitingPings.values { ping.resume(throwing: reason) }

    let waiters = closeWaiters
    closeWaiters = []
    for waiter in waiters { waiter.resume(returning: reason) }
  }
}

/// The events of one subscription. Ending the iteration sends `unsubscribe`.
public struct SidecarSubscription: AsyncSequence, Sendable {
  public typealias Element = JSONValue

  public let id: String
  public let channel: String
  let stream: AsyncThrowingStream<JSONValue, Error>

  public func makeAsyncIterator() -> AsyncThrowingStream<JSONValue, Error>.AsyncIterator {
    stream.makeAsyncIterator()
  }
}
