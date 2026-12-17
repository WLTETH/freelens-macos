/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation
import KubeKit
import Synchronization
import SwiftUI
import Testing

@testable import AppFeatures

@MainActor
@Suite struct ResourceStoreRegistryTests {
  @Test func givesOneStorePerKind() {
    let session = ResourceKitFixtures.session()
    let first = session.stores.store(of: Service.self)
    let second = session.stores.store(of: Service.self)
    #expect(first === second)
    #expect(session.stores.store(of: ConfigMap.self) !== (first as AnyObject))
  }

  @Test func givesTheStoresOfTheSessionForTheirKinds() {
    let session = ResourceKitFixtures.session()
    #expect(session.stores.store(of: KubeEvent.self) === session.events)
    #expect(session.stores.store(of: Pod.self) === session.pods)
    #expect(session.stores.store(of: Node.self) === session.nodes)
    #expect(session.stores.store(of: Namespace.self) === session.namespaces)
    #expect(Set(session.stores.resources.map(\.plural)) == ["events", "pods", "nodes", "namespaces"])
  }

  @Test func watchesShareOneLoadAndOneWatch() async {
    let transport = RecordingTransport()
    let session = ResourceKitFixtures.session(transport: transport)
    let store = session.stores.store(of: ConfigMap.self)
    let first = session.stores.watch(store)
    let second = session.stores.watch(store)
    await waitUntil { transport.paths(watch: true).count == 1 }
    #expect(transport.paths() == ["/api/v1/namespaces/default/configmaps"])
    #expect(transport.paths(watch: true).count == 1)
    first.cancel()
    second.cancel()
    session.stop()
  }

  @Test func loadsAgainWhenTheSelectedNamespacesChange() async {
    let transport = RecordingTransport()
    let session = ResourceKitFixtures.session(transport: transport)
    let store = session.stores.store(of: ConfigMap.self)
    let watch = session.stores.watch(store)
    await waitUntil { transport.paths(watch: true).count == 1 }
    session.selection.selectSingle("kube-system")
    await waitUntil { transport.paths().contains("/api/v1/namespaces/kube-system/configmaps") }
    #expect(transport.paths().last == "/api/v1/namespaces/kube-system/configmaps")
    watch.cancel()
    session.stop()
  }

  @Test func aClusterWideKindLoadsOnceForAllNamespaces() async {
    let transport = RecordingTransport()
    let session = ResourceKitFixtures.session(transport: transport)
    let watch = session.stores.watch(session.stores.store(of: StorageClass.self))
    await waitUntil { transport.paths(watch: true).count == 1 }
    #expect(transport.paths() == ["/apis/storage.k8s.io/v1/storageclasses"])
    session.selection.selectSingle("kube-system")
    try? await Task.sleep(for: .milliseconds(50))
    #expect(transport.paths() == ["/apis/storage.k8s.io/v1/storageclasses"])
    watch.cancel()
    session.stop()
  }

  @Test func collectsLoadErrorsWithThePathOfTheList() async {
    let session = ResourceKitFixtures.session(transport: FailingTransport())
    let watch = session.stores.watch(session.stores.store(of: ConfigMap.self))
    await waitUntil { !watch.loadErrors.isEmpty }
    #expect(watch.loadErrors == ["Failed to load /api/v1/configmaps: forbidden"])
    watch.cancel()
    session.stop()
  }

  @Test func aCancelledLoadAddsNoErrorAfterTheNamespacesChanged() async {
    let transport = GatedTransport()
    let session = ResourceKitFixtures.session(transport: transport)
    let watch = session.stores.watch(session.stores.store(of: ConfigMap.self))
    await waitUntil { transport.isHeld }
    session.selection.selectSingle("kube-system")
    await waitUntil { transport.requestCount >= 2 }
    transport.release()
    try? await Task.sleep(for: .milliseconds(100))
    #expect(watch.loadErrors.isEmpty)
    watch.cancel()
    session.stop()
  }
}

/// Holds the list of the `default` namespace until released, then refuses it with a 403.
private final class GatedTransport: KubeTransport {
  private let state = Mutex<(held: Bool, count: Int)>((false, 0))
  private let gate = AsyncStream<Void>.makeStream()

  var isHeld: Bool { state.withLock { $0.held } }
  var requestCount: Int { state.withLock { $0.count } }
  func release() { gate.continuation.finish() }

  func send(_ request: KubeRequest) async throws -> KubeResponse {
    state.withLock { $0.count += 1 }
    if request.path.contains("/namespaces/default/configmaps") {
      state.withLock { $0.held = true }
      for await _ in gate.stream {}
      return KubeResponse(status: 403, body: Data(#"{"kind":"Status","code":403,"message":"forbidden"}"#.utf8))
    }
    return KubeResponse(
      status: 200, body: Data(#"{"kind":"List","apiVersion":"v1","metadata":{"resourceVersion":"1"},"items":[]}"#.utf8))
  }

  func stream(_ request: KubeRequest) async throws -> KubeStreamResponse {
    let (lines, _) = AsyncThrowingStream<Data, Error>.makeStream()
    return KubeStreamResponse(status: 200, lines: lines)
  }
}

/// Refuses every request with a 403.
private struct FailingTransport: KubeTransport {
  func send(_ request: KubeRequest) async throws -> KubeResponse {
    KubeResponse(status: 403, body: Data(#"{"kind":"Status","code":403,"message":"forbidden"}"#.utf8))
  }

  func stream(_ request: KubeRequest) async throws -> KubeStreamResponse {
    throw KubeError.http(403)
  }
}

@MainActor
@Suite struct ClusterResourcesTests {
  private func resources(_ registrations: [ClusterResourceRegistration]) -> ClusterResources {
    ClusterResources(registrations: registrations, notifications: nil, defaults: ResourceKitFixtures.defaults())
  }

  @Test func findsThePageWithTheLongestMatchingPath() {
    let resources = resources([
      .page("/helm") { _ in Text("helm") }, .page("/helm/releases") { _ in Text("releases") },
      .page("/events") { _ in Text("events") },
    ])
    #expect(resources.page(for: "/helm/releases/default/web")?.path == "/helm/releases")
    #expect(resources.page(for: "/helm/charts")?.path == "/helm")
    #expect(resources.page(for: "/events")?.path == "/events")
    #expect(resources.page(for: "/eventsx") == nil)
    #expect(resources.page(for: "/pods") == nil)
  }

  @Test func theListOfFeaturesHasTheEventsPage() {
    let resources = ClusterResources(defaults: ResourceKitFixtures.defaults())
    #expect(resources.page(for: "/events")?.path == "/events")
    #expect(resources.kind(for: ResourceLink("/api/v1/namespaces/default/events/e1")!)?.resource == KubeEvent.resource)
    #expect(resources.kind(for: ResourceLink("/apis/example.com/v1/namespaces/default/widgets/w1")!) == nil)
  }

  @Test func findsTheKindOfALinkByVersionFirst() {
    let v1 = KubeResource(group: "g", version: "v1", plural: "things", kind: "Thing", isNamespaced: true)
    let v2 = KubeResource(group: "g", version: "v2", plural: "things", kind: "Thing", isNamespaced: true)
    let resources = resources([.kind(ResourceKind(ConfigMap.self, resource: v1)), .kind(ResourceKind(ConfigMap.self, resource: v2))])
    #expect(resources.kind(for: ResourceLink("/apis/g/v2/namespaces/a/things/t")!)?.resource == v2)
    #expect(resources.kind(for: ResourceLink("/apis/g/v3/namespaces/a/things/t")!)?.resource == v1)
  }

  @Test func linksAWarningOfTheOverviewByItsKind() {
    let session = ResourceKitFixtures.session()
    let resources = resources([])
    let target = ClusterIssueTarget(kind: "Pod", name: "p1", namespace: "default", uid: "u1", selfLink: nil)
    #expect(resources.link(of: target, in: session)?.path == "/api/v1/namespaces/default/pods/p1")
    let unknown = ClusterIssueTarget(kind: "Widget", name: "w", namespace: nil, uid: nil, selfLink: nil)
    #expect(resources.link(of: unknown, in: session) == nil)
  }

  @Test func theContextOpensAndTogglesTheDetails() {
    let session = ResourceKitFixtures.session()
    let context = ResourceKitFixtures.context(session: session)
    context.showDetails("/api/v1/nodes/n1")
    #expect(session.detailsLink == "/api/v1/nodes/n1")
    context.toggleDetails("/api/v1/nodes/n1")
    #expect(session.detailsLink == nil)
    context.toggleDetails("/api/v1/nodes/n2")
    #expect(session.detailsLink == "/api/v1/nodes/n2")
    context.hideDetails()
    #expect(session.detailsLink == nil)
    context.filterByNamespace("kube-system")
    #expect(session.selection.selectedNamespaces == ["kube-system"])
  }
}
