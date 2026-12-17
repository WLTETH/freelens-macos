/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation
import Synchronization
import Testing

@testable import KubeKit

/// A kind that checks the preferred version and has a fallback base, as `Ingress` does.
private struct Versioned: KubeObject, Equatable {
  struct Metadata: Codable, Equatable {
    var name: String
    var namespace: String?
    var selfLink: String?
  }

  var kind: String?
  var apiVersion: String?
  var metadata: Metadata

  static let versionOptions = KubeVersionOptions(
    checkPreferredVersion: true, fallbackApiBases: ["/apis/extensions/v1beta1/ingresses"],
    allowedUsableVersions: ["networking.k8s.io": ["v1", "v1beta1"]])

  var uid: String? { nil }
  var name: String { metadata.name }
  var namespace: String? { metadata.namespace }
  var resourceVersion: String? { nil }
  var selfLink: String? { metadata.selfLink }

  func completing(kind: String?, apiVersion: String?, selfLink: String) -> Versioned {
    var copy = self
    if let kind { copy.kind = kind }
    if let apiVersion { copy.apiVersion = apiVersion }
    if copy.metadata.selfLink?.isEmpty ?? true { copy.metadata.selfLink = selfLink }
    return copy
  }
}

private let ingresses = KubeResource(
  group: "networking.k8s.io", version: "v1", plural: "ingresses", kind: "Ingress", isNamespaced: true)

private func ok(_ json: String) -> KubeResponse { KubeResponse(status: 200, body: Data(json.utf8)) }

private func object(_ name: String, _ namespace: String = "default") -> KubeResponse {
  ok(#"{"metadata":{"name":"\#(name)","namespace":"\#(namespace)"}}"#)
}

private func json(_ data: Data?) throws -> [String: Any] {
  try #require(data.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] })
}

@Suite struct KubeClientVerbsTests {
  // MARK: Verbs

  @Test func createPostsToTheNamespaceAndSetsKindAndMetadata() async throws {
    let transport = StubTransport(send: { _ in object("p", "a") })
    let created = try await KubeClient(transport: transport).create(
      TestPod.self, resource: pods, name: "p", namespace: "a",
      body: Data(#"{"metadata":{"labels":{"x":"y"},"name":"other"},"spec":{}}"#.utf8))

    let request = try #require(transport.requests.first)
    #expect(request.method == "POST")
    #expect(request.path == "/api-kube/api/v1/namespaces/a/pods")
    #expect(request.headers["Content-Type"] == "application/json")
    let body = try json(request.body)
    #expect(body["kind"] as? String == "Pod")
    #expect(body["apiVersion"] as? String == "v1")
    let metadata = try #require(body["metadata"] as? [String: Any])
    #expect(metadata["name"] as? String == "p")
    #expect(metadata["namespace"] as? String == "a")
    #expect((metadata["labels"] as? [String: String]) == ["x": "y"])
    #expect(body["spec"] != nil)
    #expect(created.name == "p")
    #expect(created.metadata.selfLink == "/api/v1/namespaces/a/pods/p")
  }

  @Test func createWithoutANamespaceUsesDefaultAndKeepsTheBodyName() async throws {
    let transport = StubTransport(send: { _ in object("p") })
    _ = try await KubeClient(transport: transport).create(
      TestPod.self, resource: pods, body: Data(#"{"metadata":{"name":"p"}}"#.utf8))

    let request = try #require(transport.requests.first)
    #expect(request.path == "/api-kube/api/v1/namespaces/default/pods")
    let metadata = try #require(try json(request.body)["metadata"] as? [String: Any])
    #expect(metadata["name"] as? String == "p")
    #expect(metadata["namespace"] == nil)
  }

  @Test func createFailsOnABodyThatIsNotAnObjectAndOnAnErrorStatus() async throws {
    let transport = StubTransport(send: { _ in KubeResponse(status: 409, body: statusJSON(code: 409, message: "exists")) })
    await #expect(throws: KubeError.self) {
      try await KubeClient(transport: transport).create(TestPod.self, resource: pods, body: Data("[]".utf8))
    }
    #expect(transport.requests.isEmpty)

    do {
      _ = try await KubeClient(transport: transport).create(TestPod.self, resource: pods, body: Data("{}".utf8))
      Issue.record("expected a failure")
    } catch let KubeError.status(status) {
      #expect(status.code == 409)
    }
  }

  @Test func updatePutsTheObjectWithItsName() async throws {
    let transport = StubTransport(send: { _ in object("p", "a") })
    let updated = try await KubeClient(transport: transport).update(
      TestPod.self, resource: pods, name: "p", namespace: "a", body: Data(#"{"metadata":{"labels":{"x":"y"}}}"#.utf8))

    let request = try #require(transport.requests.first)
    #expect(request.method == "PUT")
    #expect(request.path == "/api-kube/api/v1/namespaces/a/pods/p")
    let metadata = try #require(try json(request.body)["metadata"] as? [String: Any])
    #expect(metadata["name"] as? String == "p")
    #expect(metadata["namespace"] as? String == "a")
    #expect((metadata["labels"] as? [String: String]) == ["x": "y"])
    #expect(updated.name == "p")
  }

  @Test func deleteSendsTheBackgroundPolicyAndNoBodyByDefault() async throws {
    let transport = StubTransport(send: { _ in ok(#"{"kind":"Status","status":"Success"}"#) })
    try await KubeClient(transport: transport).delete(TestPod.self, resource: pods, name: "p", namespace: "a")

    let request = try #require(transport.requests.first)
    #expect(request.method == "DELETE")
    #expect(request.path == "/api-kube/api/v1/namespaces/a/pods/p?propagationPolicy=Background")
    #expect(request.body == nil)
  }

  @Test func deleteSendsPolicyInTheQueryAndOptionsInTheBody() async throws {
    let transport = StubTransport(send: { _ in ok("{}") })
    let options = KubeDeleteOptions(
      gracePeriodSeconds: 0, preconditions: .init(uid: "u1"), propagationPolicy: .orphan, dryRun: ["All"])
    try await KubeClient(transport: transport).delete(
      TestPod.self, resource: nodes, name: "n", propagationPolicy: .foreground, deleteOptions: options)

    let request = try #require(transport.requests.first)
    #expect(request.path == "/api-kube/api/v1/nodes/n?propagationPolicy=Foreground")
    let body = try json(request.body)
    #expect(body["kind"] as? String == "DeleteOptions")
    #expect(body["apiVersion"] as? String == "v1")
    #expect(body["gracePeriodSeconds"] as? Int == 0)
    #expect(body["propagationPolicy"] as? String == "Orphan")
    #expect(body["dryRun"] as? [String] == ["All"])
    #expect((body["preconditions"] as? [String: String]) == ["uid": "u1"])
    #expect(body["orphanDependents"] == nil)
  }

  @Test func deleteFailsOnAnErrorStatus() async throws {
    let transport = StubTransport(send: { _ in KubeResponse(status: 403, body: statusJSON(code: 403)) })
    await #expect(throws: KubeError.status(KubeStatus(code: 403, message: "", reason: "", status: "Failure"))) {
      try await KubeClient(transport: transport).delete(TestPod.self, resource: pods, name: "p")
    }
  }

  @Test func readsAndSetsTheScale() async throws {
    let transport = StubTransport(send: { request in
      request.method == "GET"
        ? ok(#"{"apiVersion":"autoscaling/v1","kind":"Scale","spec":{"replicas":2},"status":{"replicas":3,"selector":"a=b"}}"#)
        : ok(#"{"spec":{"replicas":5},"status":{"replicas":3}}"#)
    })
    let client = KubeClient(transport: transport)

    #expect(try await client.replicas(TestPod.self, resource: pods, name: "d", namespace: "a") == 3)
    let scaled = try await client.scale(TestPod.self, resource: pods, name: "d", namespace: "a", replicas: 5)
    #expect(scaled.spec?.replicas == 5)

    let get = transport.requests[0]
    #expect(get.path == "/api-kube/api/v1/namespaces/a/pods/d/scale")
    let patch = transport.requests[1]
    #expect(patch.method == "PATCH")
    #expect(patch.path == "/api-kube/api/v1/namespaces/a/pods/d/scale")
    #expect(patch.headers["Content-Type"] == "application/merge-patch+json")
    #expect((try json(patch.body)["spec"] as? [String: Int]) == ["replicas": 5])
  }

  // MARK: Version resolution

  private static func discovery(
    groups: [String: (preferred: String, versions: [String])], resources: [String: [String]]
  ) -> StubTransport.Send {
    { request in
      let path = request.path.replacingOccurrences(of: "/api-kube", with: "")
      if path.hasPrefix("/apis/") {
        let rest = String(path.dropFirst("/apis/".count))
        if let group = groups[rest] {
          let versions = group.versions.map { #"{"groupVersion":"\#(rest)/\#($0)","version":"\#($0)"}"# }.joined(separator: ",")
          return ok(
            #"{"preferredVersion":{"groupVersion":"\#(rest)/\#(group.preferred)","version":"\#(group.preferred)"},"versions":[\#(versions)]}"#)
        }
        if let names = resources[rest] {
          return ok(#"{"resources":[\#(names.map { #"{"name":"\#($0)"}"# }.joined(separator: ","))]}"#)
        }
        // A request for the objects, once the version is known.
        if rest.contains("/ingresses") {
          return rest.hasSuffix("/ingresses?limit=500") ? ok(#"{"metadata":{"resourceVersion":"1"},"items":[]}"#) : object("i", "a")
        }
        return KubeResponse(status: 404, body: statusJSON(code: 404))
      }
      return object("i", "a")
    }
  }

  @Test func usesThePreferredVersionBeforeGetAndCachesIt() async throws {
    let transport = StubTransport(
      send: Self.discovery(
        groups: ["networking.k8s.io": ("v1beta1", ["v1", "v1beta1"])],
        resources: ["networking.k8s.io/v1beta1": ["ingresses"], "networking.k8s.io/v1": ["ingresses"]]))
    let client = KubeClient(transport: transport)

    let first = try await client.get(Versioned.self, resource: ingresses, name: "i", namespace: "a")
    _ = try await client.get(Versioned.self, resource: ingresses, name: "i", namespace: "a")

    #expect(first.metadata.selfLink == "/apis/networking.k8s.io/v1beta1/namespaces/a/ingresses/i")
    #expect(
      transport.requests.map(\.path) == [
        "/api-kube/apis/networking.k8s.io", "/api-kube/apis/networking.k8s.io/v1beta1",
        "/api-kube/apis/networking.k8s.io/v1beta1/namespaces/a/ingresses/i",
        "/api-kube/apis/networking.k8s.io/v1beta1/namespaces/a/ingresses/i",
      ])
  }

  @Test func allowedVersionsLimitTheChoiceAndOrderKeepsPreferredFirst() async throws {
    // v2 is preferred by the server but not allowed; v1 is the first allowed one that lists the resource.
    let transport = StubTransport(
      send: Self.discovery(
        groups: ["networking.k8s.io": ("v2", ["v2", "v1", "v1beta1"])],
        resources: [
          "networking.k8s.io/v2": ["ingresses"], "networking.k8s.io/v1": ["ingresses"],
          "networking.k8s.io/v1beta1": ["ingresses"],
        ]))
    let list = try await KubeClient(transport: transport).list(Versioned.self, resource: ingresses)

    #expect(list.items.isEmpty)
    #expect(
      transport.requests.map(\.path).prefix(3) == [
        "/api-kube/apis/networking.k8s.io", "/api-kube/apis/networking.k8s.io/v1",
        "/api-kube/apis/networking.k8s.io/v1/ingresses?limit=500",
      ])
  }

  @Test func skipsAVersionThatLacksTheResource() async throws {
    let transport = StubTransport(
      send: Self.discovery(
        groups: ["networking.k8s.io": ("v1", ["v1", "v1beta1"])],
        resources: ["networking.k8s.io/v1": ["other"], "networking.k8s.io/v1beta1": ["ingresses"]]))
    let fetched = try await KubeClient(transport: transport).get(Versioned.self, resource: ingresses, name: "i")

    #expect(fetched.metadata.selfLink == "/apis/networking.k8s.io/v1beta1/namespaces/a/ingresses/i")
  }

  @Test func fallsBackToTheNextBaseAndItsGroup() async throws {
    // The cluster has no networking.k8s.io: the fallback base, in the extensions group, is used.
    let transport = StubTransport(
      send: Self.discovery(
        groups: ["extensions": ("v1beta1", ["v1beta1"])], resources: ["extensions/v1beta1": ["ingresses"]]))
    let fetched = try await KubeClient(transport: transport).get(Versioned.self, resource: ingresses, name: "i", namespace: "a")

    #expect(fetched.metadata.selfLink == "/apis/extensions/v1beta1/namespaces/a/ingresses/i")
    #expect(transport.requests.last?.path == "/api-kube/apis/extensions/v1beta1/namespaces/a/ingresses/i")
  }

  @Test func failsWhenNoBaseHasTheResource() async throws {
    let transport = StubTransport(send: Self.discovery(groups: [:], resources: [:]))
    do {
      _ = try await KubeClient(transport: transport).get(Versioned.self, resource: ingresses, name: "i")
      Issue.record("expected a failure")
    } catch KubeError.invalidResponse(let message) {
      #expect(message.contains("Can't find working API for the Kubernetes resource ingresses"))
    }
    // Both bases were tried, and nothing was fetched.
    #expect(transport.requests.map(\.path) == ["/api-kube/apis/networking.k8s.io", "/api-kube/apis/extensions"])
  }

  @Test func resolvesBeforeWatchCreateDeleteAndPatch() async throws {
    let transport = StubTransport(
      send: Self.discovery(
        groups: ["networking.k8s.io": ("v1beta1", ["v1beta1"])], resources: ["networking.k8s.io/v1beta1": ["ingresses"]]),
      stream: { request in
        #expect(request.path.hasPrefix("/api-kube/apis/networking.k8s.io/v1beta1/ingresses?"))
        return WatchFeed().response
      })
    let client = KubeClient(transport: transport)

    _ = try await client.watch(Versioned.self, resource: ingresses, resourceVersion: "1")
    _ = try await client.create(Versioned.self, resource: ingresses, name: "i", namespace: "a", body: Data("{}".utf8))
    try await client.delete(Versioned.self, resource: ingresses, name: "i", namespace: "a")
    _ = try await client.patch(Versioned.self, resource: ingresses, name: "i", namespace: "a", body: Data("{}".utf8))

    let paths = transport.requests.map(\.path)
    #expect(paths.contains("/api-kube/apis/networking.k8s.io/v1beta1/namespaces/a/ingresses"))
    #expect(paths.contains("/api-kube/apis/networking.k8s.io/v1beta1/namespaces/a/ingresses/i?propagationPolicy=Background"))
    #expect(paths.contains("/api-kube/apis/networking.k8s.io/v1beta1/namespaces/a/ingresses/i"))
    // One discovery for all four calls.
    #expect(paths.filter { $0 == "/api-kube/apis/networking.k8s.io" }.count == 1)
  }

  @Test func aKindWithoutOptionsMakesNoDiscoveryRequest() async throws {
    let transport = StubTransport(send: { _ in object("p") })
    _ = try await KubeClient(transport: transport).get(TestPod.self, resource: pods, name: "p")
    #expect(transport.requests.count == 1)
  }

  @Test func parsesApiBases() {
    let parsed = KubeClient.parseApiBase("/apis/extensions/v1beta1/ingresses")
    #expect(parsed?.apiPrefix == "/apis" && parsed?.group == "extensions" && parsed?.resource == "ingresses")
    let core = KubeClient.parseApiBase("/api/v1/namespaces/a/pods/p?x=1")
    #expect(core?.apiPrefix == "/api" && core?.group == "" && core?.resource == "pods")
    #expect(KubeClient.parseApiBase("/api/v1/namespaces")?.resource == "namespaces")
    #expect(KubeClient.parseApiBase("/foo/v1/pods") == nil)
    #expect(KubeClient.parseApiBase("apis/a/v1/b") == nil)
  }

  @Test func modelsKeepTheirDeclaredOptionsThroughKubeObject() {
    func options<T: KubeObject>(_ type: T.Type) -> KubeVersionOptions { T.versionOptions }
    #expect(options(Ingress.self) == Ingress.versionOptions)
    #expect(options(Ingress.self).checkPreferredVersion)
    #expect(options(Pod.self) == .fixed)
  }
}
