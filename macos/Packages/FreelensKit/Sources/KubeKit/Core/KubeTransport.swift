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

    let (lines, continuation) = AsyncThrowingStream<Data, Error>.makeStream()
    let task = Task {
      do {
        for try await line in bytes.lines { continuation.yield(Data(line.utf8)) }
        continuation.finish()
      } catch {
        continuation.finish(throwing: error)
      }
    }
    continuation.onTermination = { _ in task.cancel() }

    return KubeStreamResponse(status: http.statusCode, lines: lines)
  }
}
