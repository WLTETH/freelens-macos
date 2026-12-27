/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import DesignSystem
import Foundation
import KubeKit
import SidecarClient
import SwiftUI
import Testing

@testable import AppFeatures

@MainActor
@Suite struct PodsListTests {
  private func context() -> ResourceContext {
    ResourceKitFixtures.context(
      session: ResourceKitFixtures.session(), page: "/pods", registrations: PodsResources.registrations)
  }

  @Test func registersThePageAndTheKindWithOneLine() {
    let resources = ClusterResources(registrations: ClusterResourcePages.all.flatMap { $0 }, notifications: nil, defaults: ResourceKitFixtures.defaults())
    #expect(resources.page(for: "/pods") != nil)
    #expect(resources.page(for: "/events") != nil)
    let link = ResourceLink("/api/v1/namespaces/default/pods/web")!
    #expect(resources.kind(for: link) != nil)
  }

  @Test func hasTheColumnsOfTheElectronListInTheOrderOfTheirPriority() {
    let context = context()
    let columns = PodsResources.columns(context, model: PodsPageModel())
    #expect(
      columns.map(\.id) == [
        "name", "warning", "namespace", "containers", "ports", "cpuUsage", "memoryUsage", "restarts", "owners", "ip",
        "node", "qos", "age", "status", "logs",
      ])
    #expect(
      columns.map(\.title) == [
        "Name", "Warning", "Namespace", "Containers", "Ports", "CPU", "Memory", "Restarts", "Controlled By", "IP",
        "Node", "QoS", "Age", "Status", "Logs",
      ])
    // The warning and logs columns do not sort.
    #expect(columns.filter { $0.sortKey == nil }.map(\.id) == ["warning", "logs"])
  }

  @Test func listsThePodsAsWorkloadsPodsWithTheElectronDefaults() {
    let list = PodsResources.list(model: PodsPageModel())
    #expect(list.tableId == "workloads_pods")
    #expect(list.title == "Pods")
    #expect(list.searchPrompt == "Search Pods...")
    #expect(list.isConfigurable)
    #expect(list.isSelectable)
    #expect(list.defaultHiddenColumns == ["ip", "node", "qos"])
    #expect(list.kind.resource == Pod.resource)
  }

  @Test func sortsEachColumnByItsElectronKey() {
    let model = PodsPageModel()
    let columns = Dictionary(
      uniqueKeysWithValues: PodsResources.columns(context(), model: model).map { ($0.id, $0) })
    let pod = PodFixtures.pod(
      "web", owners: [["kind": "ReplicaSet", "name": "web-1", "apiVersion": "apps/v1", "uid": "u"]],
      spec: [
        "nodeName": "n1",
        "containers": [
          PodFixtures.container("app", ports: [["containerPort": 8080], ["containerPort": 9090]]),
          PodFixtures.container("side"),
        ],
      ],
      status: [
        "phase": "Pending", "podIP": "10.0.0.5", "qosClass": "Burstable",
        "containerStatuses": [
          PodFixtures.status("app", running: true, ready: true, restarts: 2),
          PodFixtures.status("side", waiting: "ImagePullBackOff", restarts: 1),
        ],
      ])
    func key(_ id: String) -> SortKey? { columns[id]?.sortKey?(pod) }
    #expect(key("name") == .text("web"))
    #expect(key("namespace") == .text("default"))
    #expect(key("containers") == .number(2))
    #expect(key("ports") == .number(8080))
    #expect(key("restarts") == .number(3))
    #expect(key("owners") == .list([.text("ReplicaSet")]))
    #expect(key("ip") == .text("10.0.0.5"))
    #expect(key("node") == .text("n1"))
    #expect(key("qos") == .text("Burstable"))
    #expect(key("status") == .text("Pending"))
    #expect(key("age") == columns["age"]?.sortKey?(pod))
  }

  @Test func sortsAPodWithoutValuesAsTheElectronListDoes() {
    let model = PodsPageModel()
    let columns = Dictionary(
      uniqueKeysWithValues: PodsResources.columns(context(), model: model).map { ($0.id, $0) })
    let bare = PodFixtures.pod("bare")
    #expect(columns["ports"]?.sortKey?(bare) == .number(0))
    #expect(columns["ip"]?.sortKey?(bare) == SortKey.none)
    #expect(columns["node"]?.sortKey?(bare) == SortKey.none)
    #expect(columns["restarts"]?.sortKey?(bare) == .number(0))
    #expect(columns["cpuUsage"]?.sortKey?(bare) == .number(0))
    #expect(columns["memoryUsage"]?.sortKey?(bare) == .number(0))
    #expect(columns["status"]?.sortKey?(bare) == .text("Waiting"))
  }

  @Test func sortsTheUsageColumnsByTheLoadedMetrics() {
    let model = PodsPageModel()
    let columns = Dictionary(
      uniqueKeysWithValues: PodsResources.columns(context(), model: model).map { ($0.id, $0) })
    let pod = PodFixtures.pod(
      "web", spec: ["containers": [PodFixtures.container("app"), PodFixtures.container("side")]])
    model.replace([
      PodFixtures.podMetrics("web", containers: [("app", "250m", "128Mi"), ("side", "100m", "64Mi"), ("gone", "1", "1Gi")])
    ])
    #expect(columns["cpuUsage"]?.sortKey?(pod) == .number(0.35))
    #expect(columns["memoryUsage"]?.sortKey?(pod) == .number(192 * 1024 * 1024))
    #expect(model.usage(of: PodFixtures.pod("other")).cpu.isNaN)
  }

  @Test func searchesNamesStatusIPsNodesAndPorts() {
    let list = PodsResources.list(model: PodsPageModel())
    let pod = PodFixtures.pod(
      "web",
      spec: [
        "nodeName": "node-7",
        "containers": [PodFixtures.container("app", ports: [["containerPort": 8080, "name": "http", "protocol": "UDP"]])],
      ],
      status: ["phase": "Running", "podIP": "10.1.2.3"])
    let texts = list.searchFilters.flatMap { $0(pod) }
    #expect(texts.contains("web"))
    #expect(texts.contains("Running"))
    #expect(texts.contains("10.1.2.3"))
    #expect(texts.contains("node-7"))
    #expect(texts.contains("http"))
    #expect(texts.contains("8080"))
    #expect(texts.contains("UDP"))
  }

  @Test func linksTheNodeColumnToTheNode() {
    let context = context()
    #expect(PodsResources.nodeLink(PodFixtures.pod("p"), context: context) == nil)
    let pod = PodFixtures.pod("p", spec: ["nodeName": "node-1"])
    #expect(PodsResources.nodeLink(pod, context: context)?.path == "/api/v1/nodes/node-1")
  }
}
