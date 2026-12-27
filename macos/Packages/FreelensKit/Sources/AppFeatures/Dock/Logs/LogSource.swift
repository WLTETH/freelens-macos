/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation
import KubeKit

/// `PodLogsQuery`.
struct LogQuery: Sendable, Equatable {
  var container: String
  var previous = false
  var timestamps = true
  var tailLines: Int?
  var sinceTime: String?
  var limitBytes: Int?

  var queryString: String {
    var items: [(String, String)] = [
      ("container", container), ("previous", String(previous)), ("timestamps", String(timestamps)),
    ]
    if let tailLines { items.append(("tailLines", String(tailLines))) }
    if let sinceTime { items.append(("sinceTime", sinceTime)) }
    if let limitBytes { items.append(("limitBytes", String(limitBytes))) }
    var allowed = CharacterSet.alphanumerics
    allowed.insert(charactersIn: "-._~")
    return items.filter { !$0.1.isEmpty }
      .map { "\($0.0)=\($0.1.addingPercentEncoding(withAllowedCharacters: allowed) ?? $0.1)" }
      .joined(separator: "&")
  }
}

/// The requests of a logs tab, with the client the cluster has at the time of each.
struct LogSource: Sendable {
  var client: @MainActor @Sendable () -> KubeClient?

  private func connected() async throws -> KubeClient {
    guard let client = await client() else { throw EditorFailure("The cluster is not connected") }
    return client
  }

  /// The pods of a namespace, of those with the labels (`key=value`) when there are any.
  func pods(namespace: String, labels: [String]) async throws -> [Pod] {
    try await connected().list(
      Pod.self, resource: Pod.resource, namespace: namespace, query: KubeQuery(labelSelector: labels)
    ).items
  }

  func logs(namespace: String, pod: String, query: LogQuery) async throws -> String {
    let resource = Pod.resource.selfLink(name: pod, namespace: namespace)
    let data = try await connected().send(
      KubeRequest(path: "\(KubeClient.apiBase)\(resource)/log?\(query.queryString)"))
    return String(decoding: data, as: UTF8.self)
  }
}
