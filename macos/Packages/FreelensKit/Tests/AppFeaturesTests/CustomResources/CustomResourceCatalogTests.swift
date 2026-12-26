/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation
import KubeKit
import SidecarClient
import Synchronization
import Testing

@testable import AppFeatures

/// Lists the definitions it is given, and sends the events of the watch that the test pushes.
private final class DefinitionTransport: KubeTransport {
  private let state = Mutex((requests: [KubeRequest](), feed: AsyncThrowingStream<Data, Error>.Continuation?.none))
  let items: String

  init(items: String) { self.items = items }

  var requests: [KubeRequest] { state.withLock { $0.requests } }
  var lists: [KubeRequest] { requests.filter { $0.path.contains("/customresourcedefinitions") && !$0.path.contains("watch=1") } }
  var isWatching: Bool { state.withLock { $0.feed != nil } }

  func push(_ event: String) {
    _ = state.withLock { $0.feed }?.yield(Data(event.utf8))
  }

  func send(_ request: KubeRequest) async throws -> KubeResponse {
    state.withLock { $0.requests.append(request) }
    // The version discovery of the group of the definitions.
    if request.path.hasSuffix("/apis/apiextensions.k8s.io") {
      let version = #"{"groupVersion":"apiextensions.k8s.io/v1","version":"v1"}"#
      return KubeResponse(status: 200, body: Data(#"{"preferredVersion":\#(version),"versions":[\#(version)]}"#.utf8))
    }
    if request.path.hasSuffix("/apis/apiextensions.k8s.io/v1") {
      return KubeResponse(status: 200, body: Data(#"{"resources":[{"name":"customresourcedefinitions"}]}"#.utf8))
    }
    let body = #"{"kind":"List","apiVersion":"v1","metadata":{"resourceVersion":"1"},"items":[\#(items)]}"#
    return KubeResponse(status: 200, body: Data(body.utf8))
  }

  func stream(_ request: KubeRequest) async throws -> KubeStreamResponse {
    let (lines, continuation) = AsyncThrowingStream<Data, Error>.makeStream()
    state.withLock {
      $0.requests.append(request)
      $0.feed = continuation
    }
    continuation.onTermination = { [self] _ in state.withLock { $0.feed = nil } }
    return KubeStreamResponse(status: 200, lines: lines)
  }
}

@MainActor
@Suite struct CustomResourceCatalogTests {
  func definition(_ plural: String, kind: String) -> String {
    """
    {"apiVersion":"apiextensions.k8s.io/v1","kind":"CustomResourceDefinition",
     "metadata":{"name":"\(plural).example.com","uid":"crd-\(plural)"},
     "spec":{"group":"example.com","scope":"Namespaced","names":{"kind":"\(kind)","plural":"\(plural)"},
       "versions":[{"name":"v1","served":true,"storage":true}]}}
    """
  }

  func event(_ type: String, _ definition: String) -> String {
    #"{"type":"\#(type)","object":\#(definition.replacingOccurrences(of: "\n", with: " "))}"#
  }

  @Test func followsTheStoreUntilItIsStopped() async throws {
    let transport = DefinitionTransport(items: definition("widgets", kind: "Widget"))
    let catalog = ResourceKitFixtures.session(transport: transport).customResources

    catalog.start()
    catalog.start()
    await waitUntil { catalog.isLoaded && catalog.definitions.count == 1 && transport.isWatching }
    #expect(catalog.definitions.map(\.pluralName) == ["widgets"])
    #expect(!catalog.failedLoading)
    // A second `start` does not load again.
    #expect(transport.lists.count == 1)

    transport.push(event("ADDED", definition("sheep", kind: "Sheep")))
    await waitUntil { catalog.definitions.count == 2 }
    #expect(catalog.definitions.map(\.pluralName) == ["sheep", "widgets"])

    transport.push(event("DELETED", definition("widgets", kind: "Widget")))
    await waitUntil { catalog.definitions.count == 1 }
    #expect(catalog.definitions.map(\.pluralName) == ["sheep"])

    catalog.stop()
    await waitUntil { !transport.isWatching }
    #expect(!transport.isWatching)
    // Nothing reaches the catalog after `stop`.
    transport.push(event("ADDED", definition("widgets", kind: "Widget")))
    try await Task.sleep(for: .milliseconds(200))
    #expect(catalog.definitions.map(\.pluralName) == ["sheep"])

    // It can start again, and lists what the cluster has.
    catalog.start()
    await waitUntil { transport.lists.count == 2 && transport.isWatching && catalog.definitions.map(\.pluralName) == ["widgets"] }
    #expect(catalog.definitions.map(\.pluralName) == ["widgets"])
    catalog.stop()
  }
}
