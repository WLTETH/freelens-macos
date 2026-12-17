/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation
import KubeKit
import SidecarClient

/// What runs the forwards. In the app this is the sidecar, which runs `kubectl port-forward` for each
/// forward and answers on routes of the proxy, as the Electron app does.
protocol PortForwardBackend: Sendable {
  /// Starts a forward and returns the local port. A forward that runs already answers with its port.
  func start(_ forward: ForwardedPort) async throws -> Int
  /// Stops a forward, once its local port is free again.
  func stop(_ forward: ForwardedPort) async throws
  /// The local port of a forward that runs, `nil` when none runs.
  func activePort(of forward: ForwardedPort) async throws -> Int?
}

/// The routes `/api/pods/port-forward/{namespace}/{kind}/{name}` of the proxy (`POST`, `DELETE`
/// and `GET`), for the cluster of `client`.
struct ProxyPortForwardBackend: PortForwardBackend {
  let client: KubeClient

  func start(_ forward: ForwardedPort) async throws -> Int {
    let data = try await client.send(
      KubeRequest(
        method: "POST",
        path: Self.path(
          forward, query: [("port", forward.port), ("forwardPort", forward.forwardPort), ("address", forward.address)])
      ))
    guard let port = try? JSONValue.parse(data)["port"]?.intValue else { throw PortForwardError.noPort }
    return port
  }

  func stop(_ forward: ForwardedPort) async throws {
    _ = try await client.send(
      KubeRequest(
        method: "DELETE", path: Self.path(forward, query: [("port", forward.port), ("forwardPort", forward.forwardPort)])
      ))
  }

  func activePort(of forward: ForwardedPort) async throws -> Int? {
    let data = try await client.send(
      KubeRequest(path: Self.path(forward, query: [("port", forward.port), ("forwardPort", forward.forwardPort)])))
    return try JSONValue.parse(data)["port"]?.intValue
  }

  /// The path with the query the routes read, as `JsonApi` builds it.
  static func path(_ forward: ForwardedPort, query: [(String, CustomStringConvertible)]) -> String {
    let base = "/api/pods/port-forward/\(segment(forward.namespace))/\(segment(forward.kind))/\(segment(forward.name))"
    let items = query.map { "\($0.0)=\(segment(String(describing: $0.1)))" }.joined(separator: "&")
    return items.isEmpty ? base : "\(base)?\(items)"
  }

  private static let allowed: CharacterSet = {
    var allowed = CharacterSet.alphanumerics
    allowed.insert(charactersIn: "-._~")
    return allowed
  }()

  private static func segment(_ value: String) -> String {
    value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
  }
}

enum PortForwardError: Error, CustomStringConvertible {
  case notFound
  case noPort

  var description: String {
    switch self {
    case .notFound: "port-forward not found"
    case .noPort: "the answer has no port"
    }
  }
}
