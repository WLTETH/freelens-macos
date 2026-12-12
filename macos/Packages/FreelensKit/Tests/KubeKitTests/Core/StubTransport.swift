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
  }

  var metadata: Metadata

  init(_ name: String, namespace: String? = "default", uid: String? = nil, version: String? = "1") {
    metadata = Metadata(name: name, namespace: namespace, uid: uid ?? "uid-\(namespace ?? "")-\(name)", resourceVersion: version)
  }

  var uid: String? { metadata.uid }
  var name: String { metadata.name }
  var namespace: String? { metadata.namespace }
  var resourceVersion: String? { metadata.resourceVersion }

  var json: String {
    let namespace = metadata.namespace.map { #","namespace":"\#($0)""# } ?? ""
    return #"{"metadata":{"name":"\#(name)"\#(namespace),"uid":"\#(uid ?? "")","resourceVersion":"\#(resourceVersion ?? "")"}}"#
  }
}

let pods = KubeResource(group: "", version: "v1", plural: "pods", isNamespaced: true)
let nodes = KubeResource(group: "", version: "v1", plural: "nodes", isNamespaced: false)

func listJSON(_ items: [TestPod], version: String, continue token: String? = nil) -> Data {
  let continuation = token.map { #","continue":"\#($0)""# } ?? ""
  let body = items.map(\.json).joined(separator: ",")
  return Data(#"{"kind":"PodList","metadata":{"resourceVersion":"\#(version)"\#(continuation)},"items":[\#(body)]}"#.utf8)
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
func eventually(seconds: Double = 5, _ condition: @Sendable () async -> Bool) async -> Bool {
  let deadline = ContinuousClock.now + .seconds(seconds)
  while ContinuousClock.now < deadline {
    if await condition() { return true }
    try? await Task.sleep(for: .milliseconds(5))
  }
  return await condition()
}
