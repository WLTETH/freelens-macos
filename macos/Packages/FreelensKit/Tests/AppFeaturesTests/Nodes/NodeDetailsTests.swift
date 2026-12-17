/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import DesignSystem
import Foundation
import KubeKit
import Testing

@testable import AppFeatures

@Suite struct NodeDetailsLogicTests {
  typealias L = NodeDetailsLogic

  @Test func showsMemoryAndStorageInBinaryUnitsWithTheValueAsTooltip() {
    let rows = L.resources(["cpu": "4", "memory": "8Gi", "ephemeral-storage": "107374182400", "pods": "110"])
    #expect(rows.map(\.name) == ["cpu", "ephemeral-storage", "memory", "pods"])
    #expect(rows[0].value == "4" && rows[0].tooltip == nil)
    #expect(rows[1].value == NodeLogic.bytesToUnits(107_374_182_400) && rows[1].tooltip == "107374182400")
    #expect(rows[2].value == NodeLogic.bytesToUnits(8 * 1024 * 1024 * 1024) && rows[2].tooltip == "8Gi")
    #expect(rows[3].value == "110")
    #expect(L.resources(nil).isEmpty)
  }

  @Test func keepsAMemoryValueThatDoesNotParse() {
    let rows = L.resources(["memory": "lots"])
    #expect(rows[0].value == "lots" && rows[0].tooltip == nil)
  }

  private let images = L.images(
    WorkloadFixtures.decode(
      [ContainerImage].self,
      #"[{"names":["docker.io/library/nginx@sha256:aaa","docker.io/library/nginx:1.25"],"sizeBytes":200},{"names":["registry/app@sha256:bbb"],"sizeBytes":900},{"names":["alpine:3"]}]"#
    ))

  @Test func splitsTheNamesOfAnImageIntoTagsAndDigests() {
    #expect(images[0].tags == ["docker.io/library/nginx:1.25"])
    #expect(images[0].digests == ["docker.io/library/nginx@sha256:aaa"])
    #expect(images[0].digestTooltip == "docker.io/library/nginx@sha256:aaa")
    #expect(images[1].references == ["registry/app@sha256:bbb"])
    #expect(images[1].digestTooltip == nil)
    #expect(images[1].name == "registry/app@sha256:bbb")
  }

  @Test func filtersByNameTagOrDigestIgnoringCase() {
    #expect(L.filter(images, search: "  NGINX ").count == 1)
    #expect(L.filter(images, search: "sha256:bbb").count == 1)
    #expect(L.filter(images, search: "").count == 3)
    #expect(L.filter(images, search: "zzz").isEmpty)
  }

  @Test func sortsTheImagesBySizeLargestFirstByDefault() {
    #expect(L.sorted(images, by: .size, direction: .desc).map { $0.sizeBytes ?? 0 } == [900, 200, 0])
    #expect(L.sorted(images, by: .name, direction: .asc).map(\.name).first == "alpine:3")
  }

  @Test func listsTheAddressesOfANode() {
    let node = NodeFixtures.decode(
      Node.self,
      NodeFixtures.nodeJSON(
        status: #""addresses":[{"type":"InternalIP","address":"10.0.0.1"},{"type":"Hostname","address":"n1"}]"#))
    #expect(L.addresses(node) == ["InternalIP: 10.0.0.1", "Hostname: n1"])
    #expect(L.addresses(NodeFixtures.node()) == nil)
  }
}

@MainActor
@Suite struct NodesRegistrationTests {
  @Test func registersTheNodePageAndTheAccessControlPages() {
    let paths = ClusterResourcePages.all.flatMap { $0 }.flatMap { $0.pages }.map { $0.path }
    for path in [
      "/nodes", "/service-accounts", "/roles", "/cluster-roles", "/role-bindings", "/cluster-role-bindings",
      "/pod-security-policies",
    ] {
      #expect(paths.contains(path), "\(path) is not registered")
    }
  }

  @Test func listsNodesWithTheColumnsOfTheElectronTable() {
    let context = ResourceKitFixtures.context(session: ResourceKitFixtures.session(), page: "/nodes")
    let columns = NodesResources.columns(context, model: NodesPageModel())
    #expect(
      columns.map(\.id) == [
        "name", "cpu", "memory", "disk", "pods", "instanceType", "nodeGroup", "capacityType", "roles", "taints",
        "version", "kernelVersion", "internalIp", "age", "schedulable", "condition",
      ])
  }
}
