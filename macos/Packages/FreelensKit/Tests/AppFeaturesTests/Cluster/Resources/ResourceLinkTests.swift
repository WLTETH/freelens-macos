/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import KubeKit
import Testing

@testable import AppFeatures

@Suite struct ResourceLinkTests {
  @Test func readsTheLinkOfANamespacedObject() throws {
    let link = try #require(ResourceLink("/apis/apps/v1/namespaces/default/deployments/web"))
    #expect(link.apiPrefix == "/apis")
    #expect(link.group == "apps")
    #expect(link.version == "v1")
    #expect(link.namespace == "default")
    #expect(link.plural == "deployments")
    #expect(link.name == "web")
    #expect(link.path == "/apis/apps/v1/namespaces/default/deployments/web")
  }

  @Test func readsTheLinkOfAClusterWideObjectAndOfANamespace() throws {
    let node = try #require(ResourceLink("/api/v1/nodes/kind-control-plane"))
    #expect(node.group.isEmpty)
    #expect(node.namespace == nil)
    #expect(node.plural == "nodes")
    #expect(node.path == "/api/v1/nodes/kind-control-plane")
    let namespace = try #require(ResourceLink("/api/v1/namespaces/default"))
    #expect(namespace.plural == "namespaces")
    #expect(namespace.name == "default")
    #expect(namespace.namespace == nil)
  }

  @Test func refusesAPathThatNamesNoObject() {
    #expect(ResourceLink("/api/v1/pods") == nil)
    #expect(ResourceLink("/events") == nil)
    #expect(ResourceLink("") == nil)
    #expect(ResourceLink("/api/v1/namespaces/default/pods") == nil)
  }

  @Test func aClusterWideKindDropsTheNamespaceAndANamespacedOneDefaultsIt() {
    #expect(ResourceLink(resource: Node.resource, name: "n1", namespace: "default").path == "/api/v1/nodes/n1")
    #expect(ResourceLink(resource: Pod.resource, name: "p1", namespace: nil).path == "/api/v1/namespaces/default/pods/p1")
  }

  @Test func looksUpAKnownKindByKindAndApiVersion() {
    let link = ResourceLink.lookup(
      kind: "Node", apiVersion: "v1", name: "n1", namespace: nil, parentNamespace: "default",
      resources: [Node.resource, Pod.resource])
    #expect(link?.path == "/api/v1/nodes/n1")
  }

  @Test func guessesThePluralOfAnUnknownKind() {
    // As `lookupApiLink`: the default prefix is `/apis`, and the namespace of the parent applies.
    let link = ResourceLink.lookup(
      kind: "Deployment", apiVersion: "apps/v1", name: "web", namespace: nil, parentNamespace: "default", resources: [])
    #expect(link?.path == "/apis/apps/v1/namespaces/default/deployments/web")
    let known = ResourceLink.lookup(
      kind: "Pod", apiVersion: nil, name: "p1", namespace: "kube-system", parentNamespace: "default",
      resources: [KubeResource(group: "", version: "v1", plural: "pods", kind: "Other", isNamespaced: true)])
    #expect(known?.path == "/api/v1/namespaces/kube-system/pods/p1")
    #expect(ResourceLink.lookup(kind: nil, apiVersion: "v1", name: "x", namespace: nil, parentNamespace: nil, resources: []) == nil)
  }

  @Test func pluralizesAsTheElectronApp() {
    #expect(ResourceLink.lowerAndPluralize("Policy") == "policies")
    #expect(ResourceLink.lowerAndPluralize("Ingress") == "ingresses")
    #expect(ResourceLink.lowerAndPluralize("Box") == "boxes")
    #expect(ResourceLink.lowerAndPluralize("Batch") == "batches")
    #expect(ResourceLink.lowerAndPluralize("Pod") == "pods")
  }

  @Test func matchesAResourceByGroupAndPlural() throws {
    let link = try #require(ResourceLink("/apis/autoscaling/v1/namespaces/a/horizontalpodautoscalers/h"))
    let v2 = KubeResource(
      group: "autoscaling", version: "v2", plural: "horizontalpodautoscalers", kind: "HorizontalPodAutoscaler",
      isNamespaced: true)
    #expect(link.matches(v2))
    #expect(!link.matches(Pod.resource))
  }
}
