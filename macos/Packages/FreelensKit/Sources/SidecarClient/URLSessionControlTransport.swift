/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation
import Synchronization

/// The control channel over `URLSessionWebSocketTask`, authenticated with the token
/// of the pipe handshake.
public final class URLSessionControlTransport: NSObject, ControlTransport, Sendable {
  private struct State {
    var opened: CheckedContinuation<Void, Error>?
    var isOpen = false
    var closeCode: Int?
  }

  private let task: URLSessionWebSocketTask
  private let session: URLSession
  private let state = Mutex(State())

  private init(request: URLRequest, delegate: Delegate) {
    let configuration = URLSessionConfiguration.ephemeral
    // The control channel is on loopback; no system proxy, cache or credential applies.
    configuration.connectionProxyDictionary = [:]
    configuration.urlCache = nil
    configuration.urlCredentialStorage = nil
    configuration.httpCookieStorage = nil
    session = URLSession(configuration: configuration, delegate: delegate, delegateQueue: nil)
    task = session.webSocketTask(with: request)
    task.maximumMessageSize = maxFrameBytes
    super.init()
  }

  /// Opens the control channel that the handshake names and waits for the upgrade.
  public static func connect(
    to handshake: PipeHandshake, timeout: Duration = .seconds(10)
  ) async throws -> URLSessionControlTransport {
    try await connect(url: handshake.controlURL, token: handshake.control.token, timeout: timeout)
  }

  static func connect(url: URL, token: String, timeout: Duration) async throws
    -> URLSessionControlTransport
  {
    var request = URLRequest(url: url)
    request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
    request.timeoutInterval = TimeInterval(timeout.components.seconds) + 1

    let delegate = Delegate()
    let transport = URLSessionControlTransport(request: request, delegate: delegate)
    delegate.transport.withLock { $0 = transport }

    do {
      try await withDeadline(timeout) {
        try await withTaskCancellationHandler {
          try await withCheckedThrowingContinuation { continuation in
            transport.state.withLock { $0.opened = continuation }
            transport.task.resume()
          }
        } onCancel: {
          transport.task.cancel()
        }
      }
    } catch {
      transport.task.cancel()
      transport.session.invalidateAndCancel()
      throw error
    }

    return transport
  }

  public func send(_ text: String) async throws {
    do {
      try await task.send(.string(text))
    } catch {
      throw closedError()
    }
  }

  public func receive() async throws -> String {
    while true {
      let message: URLSessionWebSocketTask.Message

      do {
        message = try await task.receive()
      } catch {
        throw closedError()
      }

      switch message {
      case .string(let text): return text
      // The protocol uses text messages only; a binary message is not a frame.
      case .data: continue
      @unknown default: continue
      }
    }
  }

  public func close(code: Int) async {
    task.cancel(with: URLSessionWebSocketTask.CloseCode(rawValue: code) ?? .normalClosure, reason: nil)
    session.finishTasksAndInvalidate()
  }

  private func closedError() -> SidecarClientError {
    let received = state.withLock { $0.closeCode }
    let code = received ?? (task.closeCode == .invalid ? nil : task.closeCode.rawValue)
    return .closed(code: code)
  }

  fileprivate func didOpen() {
    state.withLock { state in
      state.isOpen = true
      state.opened?.resume()
      state.opened = nil
    }
  }

  fileprivate func didClose(code: Int) {
    state.withLock { $0.closeCode = code }
  }

  fileprivate func didComplete(response: URLResponse?) {
    let status = (response as? HTTPURLResponse)?.statusCode
    let error: SidecarClientError =
      switch status {
      case 401: .unauthorized
      case 403: .forbidden
      default: .connectionFailed(status: status)
      }

    state.withLock { state in
      state.opened?.resume(throwing: error)
      state.opened = nil
    }
    session.finishTasksAndInvalidate()
  }

  private final class Delegate: NSObject, URLSessionWebSocketDelegate, Sendable {
    // The session holds the delegate and the delegate the transport. Clearing it when
    // the task completes breaks that cycle.
    let transport = Mutex<URLSessionControlTransport?>(nil)

    func urlSession(
      _ session: URLSession, webSocketTask: URLSessionWebSocketTask, didOpenWithProtocol protocol: String?
    ) {
      transport.withLock { $0 }?.didOpen()
    }

    func urlSession(
      _ session: URLSession, webSocketTask: URLSessionWebSocketTask,
      didCloseWith closeCode: URLSessionWebSocketTask.CloseCode, reason: Data?
    ) {
      transport.withLock { $0 }?.didClose(code: closeCode.rawValue)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
      transport.withLock { $0 }?.didComplete(response: task.response)
      transport.withLock { $0 = nil }
    }

    // The control channel never follows a redirect: it would carry the token elsewhere.
    func urlSession(
      _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
      newRequest request: URLRequest
    ) async -> URLRequest? {
      nil
    }
  }
}

/// Runs `operation` and throws `SidecarClientError.timeout` when it takes longer than
/// `timeout`. Unlike a task group, it does not wait for an operation that ignores
/// cancellation: it cancels the operation and returns at once. The caller undoes what
/// the operation still holds, for example by closing the transport.
func withDeadline<T: Sendable>(
  _ timeout: Duration, _ operation: @escaping @Sendable () async throws -> T
) async throws -> T {
  let race = DeadlineRace<T>()

  return try await withTaskCancellationHandler {
    try await withCheckedThrowingContinuation { continuation in
      race.start(continuation, timeout: timeout, operation: operation)
    }
  } onCancel: {
    race.finish(.failure(CancellationError()))
  }
}

private final class DeadlineRace<T: Sendable>: Sendable {
  private struct State {
    var continuation: CheckedContinuation<T, Error>?
    var result: Result<T, Error>?
    var tasks: [Task<Void, Never>] = []
  }

  private let state = Mutex(State())

  func start(
    _ continuation: CheckedContinuation<T, Error>, timeout: Duration,
    operation: @escaping @Sendable () async throws -> T
  ) {
    let work = Task {
      do {
        self.finish(.success(try await operation()))
      } catch {
        self.finish(.failure(error))
      }
    }
    let timer = Task {
      try? await Task.sleep(for: timeout)
      self.finish(.failure(SidecarClientError.timeout))
    }

    let early = state.withLock { state -> Result<T, Error>? in
      guard state.result == nil else { return state.result }
      state.continuation = continuation
      state.tasks = [work, timer]
      return nil
    }

    if let early {
      // Cancelled or timed out before the continuation was stored.
      work.cancel()
      timer.cancel()
      continuation.resume(with: early)
    }
  }

  func finish(_ result: Result<T, Error>) {
    let (continuation, tasks) = state.withLock { state in
      guard state.result == nil else { return (nil as CheckedContinuation<T, Error>?, [Task<Void, Never>]()) }
      state.result = result
      defer {
        state.continuation = nil
        state.tasks = []
      }
      return (state.continuation, state.tasks)
    }

    for task in tasks { task.cancel() }
    continuation?.resume(with: result)
  }
}
