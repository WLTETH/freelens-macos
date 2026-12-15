/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation
import KubeKit
import SidecarClient
import Synchronization

@testable import AppFeatures

/// A cluster API that answers each list with the objects of its namespace, and holds every watch
/// open until the test ends. It records the requests.
final class RecordingTransport: KubeTransport {
  private let recorded = Mutex<[KubeRequest]>([])
  private let lists: @Sendable (String) -> String

  /// - Parameter lists: The items, as JSON, of the list at a path without the query.
  init(lists: @escaping @Sendable (String) -> String = { _ in "" }) {
    self.lists = lists
  }

  var requests: [KubeRequest] { recorded.withLock { $0 } }

  /// The paths of the requests with `method`, without the API base and the query.
  func paths(_ method: String = "GET", watch: Bool? = false) -> [String] {
    requests.filter { request in
      request.method == method && (watch.map { $0 == request.path.contains("watch=1") } ?? true)
    }.map { String($0.path.dropFirst(KubeClient.apiBase.count).prefix { $0 != "?" }) }
  }

  func send(_ request: KubeRequest) async throws -> KubeResponse {
    recorded.withLock { $0.append(request) }
    guard request.method == "GET" else { return KubeResponse(status: 200, body: Data(#"{"metadata":{}}"#.utf8)) }
    let path = String(request.path.dropFirst(KubeClient.apiBase.count).prefix { $0 != "?" })
    let body = #"{"kind":"List","apiVersion":"v1","metadata":{"resourceVersion":"1"},"items":[\#(lists(path))]}"#
    return KubeResponse(status: 200, body: Data(body.utf8))
  }

  func stream(_ request: KubeRequest) async throws -> KubeStreamResponse {
    recorded.withLock { $0.append(request) }
    let (lines, _) = AsyncThrowingStream<Data, Error>.makeStream()
    return KubeStreamResponse(status: 200, lines: lines)
  }
}

@MainActor
enum ResourceKitFixtures {
  static func defaults() -> UserDefaults {
    let suite = "ResourceKitTests.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite)!
    defaults.removePersistentDomain(forName: suite)
    return defaults
  }

  /// A session of cluster `c1` whose namespaces are `default` and `kube-system`, with `default`
  /// selected.
  static func session(
    transport: any KubeTransport = RecordingTransport(), namespaces: [String] = ["default", "kube-system"]
  ) -> ClusterSession {
    let selection = NamespaceSelection(clusterId: "c1", defaults: defaults())
    selection.allowedNamespaces = namespaces
    selection.accessibleNamespaces = namespaces
    return ClusterSession(clusterId: "c1", client: KubeClient(transport: transport), selection: selection)
  }

  static func context(
    session: ClusterSession, page: String = "/events", registrations: [ClusterResourceRegistration]? = nil
  ) -> ResourceContext {
    let resources = ClusterResources(
      registrations: registrations ?? ClusterResourcePages.all.flatMap { $0 }, notifications: nil, defaults: defaults())
    return ResourceContext(
      clusterId: session.clusterId, page: page, session: session, frame: ClusterFrameModel(defaults: defaults()),
      resources: resources, navigate: { _ in })
  }

  static func event(
    name: String, namespace: String = "default", uid: String? = nil, involved: (kind: String, name: String, uid: String),
    type: String = "Normal", lastTimestamp: String? = nil, created: String = "2026-01-01T10:00:00Z", count: Int? = nil
  ) -> KubeEvent {
    var json: [String: JSONValue] = [
      "apiVersion": "v1", "kind": "Event",
      "metadata": [
        "name": .string(name), "namespace": .string(namespace), "uid": .string(uid ?? "uid-\(name)"),
        "creationTimestamp": .string(created), "selfLink": .string("/api/v1/namespaces/\(namespace)/events/\(name)"),
      ],
      "involvedObject": [
        "kind": .string(involved.kind), "name": .string(involved.name), "uid": .string(involved.uid),
        "namespace": .string(namespace),
      ],
      "type": .string(type), "message": .string("message of \(name)"),
    ]
    if let lastTimestamp { json["lastTimestamp"] = .string(lastTimestamp) }
    if let count { json["count"] = .number(Double(count)) }
    return ClusterFixtures.decode(KubeEvent.self, .object(json))
  }
}
