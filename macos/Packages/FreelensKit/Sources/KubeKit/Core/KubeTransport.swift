/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation
import SidecarClient

public struct KubeRequest: Sendable, Hashable {
  public var method: String
  /// The path under the API base, with the query string.
  public var path: String
  public var headers: [String: String]
  public var body: Data?

  public init(method: String = "GET", path: String, headers: [String: String] = [:], body: Data? = nil) {
    self.method = method
    self.path = path
    self.headers = headers
    self.body = body
  }
}

public struct KubeResponse: Sendable {
  public var status: Int
  public var body: Data

  public init(status: Int, body: Data) {
    self.status = status
    self.body = body
  }
}

/// The answer to a watch request: the status, and the lines of the body as they arrive.
public struct KubeStreamResponse: Sendable {
  public var status: Int
  public var lines: AsyncThrowingStream<Data, Error>

  public init(status: Int, lines: AsyncThrowingStream<Data, Error>) {
    self.status = status
    self.lines = lines
  }
}

/// How requests reach the cluster. `ProxyKubeTransport` goes over the freelens-proxy;
/// tests put a stub in its place.
public protocol KubeTransport: Sendable {
  func send(_ request: KubeRequest) async throws -> KubeResponse
  /// Cancelling the task that reads `lines` closes the request.
  func stream(_ request: KubeRequest) async throws -> KubeStreamResponse
}

/// Requests to the Kubernetes API of one cluster through the freelens-proxy.
public struct ProxyKubeTransport: KubeTransport {
  private let proxy: ProxyClient
  private let hostHeader: String?

  /// `hostHeader` names the cluster to the proxy: `<clusterId>.renderer.freelens.app`.
  public init(proxy: ProxyClient, clusterId: String) {
    self.proxy = proxy
    hostHeader = "\(clusterId).renderer.freelens.app"
  }

  private func urlRequest(_ request: KubeRequest) throws -> URLRequest {
    var urlRequest = try proxy.request(path: request.path, method: request.method)
    if let hostHeader { urlRequest.setValue(hostHeader, forHTTPHeaderField: "Host") }
    for (name, value) in request.headers { urlRequest.setValue(value, forHTTPHeaderField: name) }
    urlRequest.httpBody = request.body
    return urlRequest
  }

  public func send(_ request: KubeRequest) async throws -> KubeResponse {
    let (data, response) = try await proxy.session.data(for: try urlRequest(request))
    guard let http = response as? HTTPURLResponse else { throw KubeError.invalidResponse("not an HTTP response") }
    return KubeResponse(status: http.statusCode, body: data)
  }

  public func stream(_ request: KubeRequest) async throws -> KubeStreamResponse {
    let (bytes, response) = try await proxy.session.bytes(for: try urlRequest(request))
    guard let http = response as? HTTPURLResponse else { throw KubeError.invalidResponse("not an HTTP response") }

    return KubeStreamResponse(status: http.statusCode, lines: KubeLineSplitter.lines(of: bytes))
  }
}

/// Splits the bytes of a watch response into lines the way the TypeScript does, on
/// `\r\n`, `\r` and `\n` only. `AsyncBytes.lines` also splits on U+0085, U+2028 and
/// U+2029, which JSON may carry unescaped in a string: an event that contains one
/// would turn into two lines that do not parse.
struct KubeLineSplitter {
  private var buffer = Data()

  /// Adds one byte. Returns the line it ends, if any. An empty line, as between the
  /// `\r` and `\n` of a CRLF, is not returned.
  mutating func push(_ byte: UInt8) -> Data? {
    guard byte == 0x0A || byte == 0x0D else {
      buffer.append(byte)
      return nil
    }
    return finish()
  }

  /// The unfinished line at the end of the input, if any.
  mutating func finish() -> Data? {
    guard !buffer.isEmpty else { return nil }
    defer { buffer = Data() }
    return buffer
  }

  static func lines<Bytes: AsyncSequence & Sendable>(of bytes: Bytes) -> AsyncThrowingStream<Data, Error>
  where Bytes.Element == UInt8 {
    let (lines, continuation) = AsyncThrowingStream<Data, Error>.makeStream()
    let task = Task {
      var splitter = KubeLineSplitter()
      do {
        for try await byte in bytes {
          if let line = splitter.push(byte) { continuation.yield(line) }
        }
        if let rest = splitter.finish() { continuation.yield(rest) }
        continuation.finish()
      } catch {
        continuation.finish(throwing: error)
      }
    }
    continuation.onTermination = { _ in task.cancel() }
    return lines
  }
}
