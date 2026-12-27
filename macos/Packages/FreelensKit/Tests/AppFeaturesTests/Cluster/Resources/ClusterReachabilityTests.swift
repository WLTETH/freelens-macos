/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation
import KubeKit
import Synchronization
import Testing

@testable import AppFeatures

/// A cluster that lists nothing, and that answers watches and `/version` only while it is up.
private final class FlakyTransport: KubeTransport {
  let isUp = Mutex(false)

  func send(_ request: KubeRequest) async throws -> KubeResponse {
    if request.path.hasPrefix(KubeClient.apiBase + "/version") {
      guard isUp.withLock({ $0 }) else { throw URLError(.cannotConnectToHost) }
      return KubeResponse(status: 200, body: Data("{}".utf8))
    }
    return KubeResponse(status: 200, body: Data(#"{"metadata":{"resourceVersion":"1"},"items":[]}"#.utf8))
  }

  func stream(_ request: KubeRequest) async throws -> KubeStreamResponse {
    guard isUp.withLock({ $0 }) else { throw URLError(.cannotConnectToHost) }
    let (lines, _) = AsyncThrowingStream<Data, Error>.makeStream()
    return KubeStreamResponse(status: 200, lines: lines)
  }
}

@MainActor
@Suite struct ClusterReachabilityTests {
  @Test func aListSaysTheClusterIsUnreachableWhileTheProbeOfItsWatchesFails() async {
    let transport = FlakyTransport()
    let selection = NamespaceSelection(clusterId: "c1", defaults: ResourceKitFixtures.defaults())
    let session = ClusterSession(
      clusterId: "c1", client: KubeClient(transport: transport), selection: selection,
      reconnectSleep: { _ in try await Task.sleep(for: .milliseconds(5)) })
    defer { session.stop() }

    _ = await session.nodes.loadAll(namespaces: [])
    let subscription = await session.nodes.subscribe()
    defer { subscription.cancel() }

    await waitUntil { session.reachability.isClusterUnreachable }
    #expect(session.reachability.isClusterUnreachable)

    transport.isUp.withLock { $0 = true }
    await waitUntil { !session.reachability.isClusterUnreachable }
    #expect(!session.reachability.isClusterUnreachable)
  }

  @Test func aLateReportDoesNotUndoANewerOne() {
    let reachability = ClusterReachability()
    reachability.apply(true, report: 2)
    reachability.apply(false, report: 1)
    #expect(reachability.isClusterUnreachable)
  }

  @Test func theTooltipIsTheOneOfElectron() {
    #expect(
      ResourceListPage<KubeEvent>.unreachableText
        == "Freelens cannot reach the cluster. The list may be out of date until it reconnects.")
  }
}
