/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import DesignSystem
import Foundation
import KubeKit
import SidecarClient
import Synchronization

@testable import AppFeatures

/// A cluster API that records every request and answers a write with the body it got, as the
/// API server answers a create or an update with the object.
final class EchoTransport: KubeTransport {
  private let recorded = Mutex<[KubeRequest]>([])
  private let failure: String?

  /// - Parameter failure: The message of a status error to answer every write with.
  init(failure: String? = nil) {
    self.failure = failure
  }

  var requests: [KubeRequest] { recorded.withLock { $0 } }

  func send(_ request: KubeRequest) async throws -> KubeResponse {
    recorded.withLock { $0.append(request) }
    if request.method == "GET" {
      return KubeResponse(status: 200, body: Data(#"{"kind":"List","items":[]}"#.utf8))
    }
    if let failure {
      let body = #"{"kind":"Status","apiVersion":"v1","status":"Failure","message":"\#(failure)","code":409}"#
      return KubeResponse(status: 409, body: Data(body.utf8))
    }
    return KubeResponse(status: 200, body: request.body ?? Data())
  }

  func stream(_ request: KubeRequest) async throws -> KubeStreamResponse {
    let (lines, _) = AsyncThrowingStream<Data, Error>.makeStream()
    return KubeStreamResponse(status: 200, lines: lines)
  }
}

/// A messaging stub that answers the request channels with a fixed value.
final class AnsweringMessaging: ShellMessaging {
  private let answer: JSONValue
  private let recorded = Mutex<[(String, JSONValue)]>([])

  init(answer: JSONValue) {
    self.answer = answer
  }

  var requests: [(channel: String, payload: JSONValue)] { recorded.withLock { $0.map { ($0.0, $0.1) } } }

  func request(_ channel: String, payload: JSONValue) async throws -> JSONValue {
    recorded.withLock { $0.append((channel, payload)) }
    return answer
  }

  func send(message channel: String, payload: JSONValue) async throws {}

  func messages(on channel: String) async throws -> AsyncThrowingStream<JSONValue, Error> {
    AsyncThrowingStream { _ in }
  }
}

@MainActor
enum ConfigFixtures {
  static func object<T: Decodable>(_ json: String) -> T {
    do {
      return try JSONDecoder().decode(T.self, from: Data(json.utf8))
    } catch {
      fatalError("Fixture does not decode: \(error)")
    }
  }

  /// A context of cluster `c1` whose notifications go to `notifications`.
  static func context(
    transport: any KubeTransport = EchoTransport(), notifications: NotificationStore? = nil
  ) -> ResourceContext {
    let session = ResourceKitFixtures.session(transport: transport)
    let resources = ClusterResources(
      registrations: ConfigResources.registrations, notifications: notifications,
      defaults: ResourceKitFixtures.defaults())
    return ResourceContext(
      clusterId: session.clusterId, page: "/configmaps", session: session,
      frame: ClusterFrameModel(defaults: ResourceKitFixtures.defaults()), resources: resources, navigate: { _ in })
  }

  static func metadata(_ name: String, namespace: String? = "default", extra: String = "") -> String {
    let namespaceJSON = namespace.map { #","namespace":"\#($0)""# } ?? ""
    return
      #""metadata":{"name":"\#(name)"\#(namespaceJSON),"uid":"uid-\#(name)","resourceVersion":"7","creationTimestamp":"2026-01-01T10:00:00Z","labels":{"app":"web"}\#(extra)}"#
  }

  static func configMap(_ name: String = "settings", data: String = #"{"a":"1","b":"two"}"#) -> ConfigMap {
    object(#"{"apiVersion":"v1","kind":"ConfigMap",\#(metadata(name)),"data":\#(data),"binaryData":{"bin":"AAEC"}}"#)
  }

  static func secret(
    _ name: String = "creds", type: String = "Opaque", data: String = #"{"user":"YWRtaW4=","pass":"czNjcjN0"}"#
  ) -> Secret {
    object(#"{"apiVersion":"v1","kind":"Secret",\#(metadata(name)),"type":"\#(type)","data":\#(data)}"#)
  }
}
