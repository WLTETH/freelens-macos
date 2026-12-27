/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation
import Synchronization

@testable import KubeKit

struct TestPod: KubeObject, Equatable {
  struct Metadata: Codable, Equatable {
    var name: String
    var namespace: String?
    var uid: String?
    var resourceVersion: String?
    var selfLink: String?
    var labels: [String: String]?
    var ownerReferences: [KubeOwnerReference]?
  }

  var kind: String?
  var apiVersion: String?
  var metadata: Metadata

  init(
    _ name: String, namespace: String? = "default", uid: String? = nil, version: String? = "1",
    labels: [String: String]? = nil, owners: [KubeOwnerReference]? = nil, selfLink: String? = nil
  ) {
    metadata = Metadata(
      name: name, namespace: namespace, uid: uid ?? "uid-\(namespace ?? "")-\(name)", resourceVersion: version,
      selfLink: selfLink, labels: labels, ownerReferences: owners)
  }

  var uid: String? { metadata.uid }
  var name: String { metadata.name }
  var namespace: String? { metadata.namespace }
  var resourceVersion: String? { metadata.resourceVersion }
  var selfLink: String? { metadata.selfLink }
  var labels: [String: String] { metadata.labels ?? [:] }
  var ownerReferences: [KubeOwnerReference] { metadata.ownerReferences ?? [] }

  func completing(kind: String?, apiVersion: String?, selfLink: String) -> TestPod {
    var copy = self
    if let kind { copy.kind = kind }
    if let apiVersion { copy.apiVersion = apiVersion }
    if copy.metadata.selfLink?.isEmpty ?? true { copy.metadata.selfLink = selfLink }
    return copy
  }

  /// The JSON of an object as the API server sends it in a list: no kind, no self link.
  var json: String {
    let namespace = metadata.namespace.map { #","namespace":"\#($0)""# } ?? ""
    let labels = metadata.labels.map { #","labels":\#(encoded($0))"# } ?? ""
    let owners = metadata.ownerReferences.map { #","ownerReferences":\#(encoded($0))"# } ?? ""
    let link = metadata.selfLink.map { #","selfLink":"\#($0)""# } ?? ""
    return
      #"{"metadata":{"name":"\#(name)"\#(namespace),"uid":"\#(uid ?? "")","resourceVersion":"\#(resourceVersion ?? "")"\#(link)\#(labels)\#(owners)}}"#
  }
}

private func encoded<V: Encodable>(_ value: V) -> String {
  let encoder = JSONEncoder()
  encoder.outputFormatting = [.sortedKeys]
  return String(decoding: (try? encoder.encode(value)) ?? Data(), as: UTF8.self)
}

let pods = KubeResource(group: "", version: "v1", plural: "pods", kind: "Pod", isNamespaced: true)
let nodes = KubeResource(group: "", version: "v1", plural: "nodes", kind: "Node", isNamespaced: false)

func listJSON(_ items: [TestPod], version: String, continue token: String? = nil) -> Data {
  let continuation = token.map { #","continue":"\#($0)""# } ?? ""
  let body = items.map(\.json).joined(separator: ",")
  return Data(#"{"kind":"PodList","apiVersion":"v1","metadata":{"resourceVersion":"\#(version)"\#(continuation)},"items":[\#(body)]}"#.utf8)
}

func statusJSON(code: Int, message: String = "") -> Data {
  Data(#"{"kind":"Status","apiVersion":"v1","code":\#(code),"message":"\#(message)","status":"Failure"}"#.utf8)
}

func watchLine(_ type: String, _ pod: TestPod) -> Data {
  Data(#"{"type":"\#(type)","object":\#(pod.json)}"#.utf8)
}

/// A stub of the proxy: answers by closure, and records what it was asked.
final class StubTransport: KubeTransport {
  typealias Send = @Sendable (KubeRequest) async throws -> KubeResponse
  typealias Stream = @Sendable (KubeRequest) async throws -> KubeStreamResponse

  private let recorded = Mutex<[KubeRequest]>([])
  private let sendHandler: Send
  private let streamHandler: Stream

  init(
    send: @escaping Send = { _ in KubeResponse(status: 404, body: statusJSON(code: 404)) },
    stream: @escaping Stream = { _ in throw KubeError.http(404) }
  ) {
    sendHandler = send
    streamHandler = stream
  }

  var requests: [KubeRequest] { recorded.withLock { $0 } }

  func send(_ request: KubeRequest) async throws -> KubeResponse {
    recorded.withLock { $0.append(request) }
    return try await sendHandler(request)
  }

  func stream(_ request: KubeRequest) async throws -> KubeStreamResponse {
    recorded.withLock { $0.append(request) }
    return try await streamHandler(request)
  }
}

/// One watch connection that the test feeds by hand.
struct WatchFeed: Sendable {
  let response: KubeStreamResponse
  private let continuation: AsyncThrowingStream<Data, Error>.Continuation

  init(status: Int = 200) {
    let (lines, continuation) = AsyncThrowingStream<Data, Error>.makeStream()
    response = KubeStreamResponse(status: status, lines: lines)
    self.continuation = continuation
  }

  func send(_ line: Data) { continuation.yield(line) }
  func finish(throwing error: Error? = nil) { continuation.finish(throwing: error) }
}

/// Waits until `condition` holds, for at most `seconds`.
func eventually(seconds: Double = 60, _ condition: @Sendable () async -> Bool) async -> Bool {
  let deadline = ContinuousClock.now + .seconds(seconds)
  while ContinuousClock.now < deadline {
    if await condition() { return true }
    try? await Task.sleep(for: .milliseconds(5))
  }
  return await condition()
}
