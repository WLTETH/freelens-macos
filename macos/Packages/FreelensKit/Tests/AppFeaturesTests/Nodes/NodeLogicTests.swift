/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation
import KubeKit
import Testing

@testable import AppFeatures

@Suite struct NodeLogicTests {
  typealias F = NodeFixtures

  @Test func readsTheInstanceTypeFromEitherLabel() {
    #expect(NodeLogic.instanceType(F.node(labels: #""node.kubernetes.io/instance-type":"m5.large""#)) == "m5.large")
    #expect(NodeLogic.instanceType(F.node(labels: #""beta.kubernetes.io/instance-type":"t3""#)) == "t3")
    #expect(NodeLogic.instanceType(F.node()) == "")
  }

  @Test func readsTheNodeGroupOfTheFirstProviderThatHasOne() {
    #expect(NodeLogic.nodeGroup(F.node(labels: #""eks.amazonaws.com/nodegroup":"workers""#)) == "workers")
    #expect(NodeLogic.nodeGroup(F.node(labels: #""cloud.google.com/gke-nodepool":"pool-1""#)) == "pool-1")
    #expect(NodeLogic.nodeGroup(F.node(labels: #""agentpool":"nodepool1","karpenter.sh/nodepool":"k""#)) == "k")
    #expect(NodeLogic.nodeGroup(F.node()) == "")
  }

  @Test(
    arguments: [
      (#""karpenter.sh/capacity-type":"spot""#, "spot"),
      (#""eks.amazonaws.com/capacityType":"ON_DEMAND""#, "on-demand"),
      (#""cloud.google.com/gke-provisioning":"standard""#, "on-demand"),
      (#""cloud.google.com/gke-provisioning":"spot""#, "spot"),
      (#""cloud.google.com/gke-spot":"true""#, "spot"),
      (#""cloud.google.com/gke-preemptible":"true""#, "preemptible"),
      (#""kubernetes.azure.com/scalesetpriority":"Regular""#, "on-demand"),
      (#""kubernetes.azure.com/scalesetpriority":"Spot""#, "spot"),
      (#""capacity-type":"RESERVED_X""#, "reserved-x"),
      ("", ""),
    ])
  func normalizesTheCapacityType(labels: String, expected: String) {
    #expect(NodeLogic.capacityType(F.node(labels: labels)) == expected)
  }

  @Test func formatsCores() {
    #expect(NodeLogic.formatCores(.nan) == "N/A")
    #expect(NodeLogic.formatCores(0.5) == "0.50")
    #expect(NodeLogic.formatCores(9.994) == "9.99")
    #expect(NodeLogic.formatCores(12.34) == "12.3")
  }

  @Test func formatsBytesAsTheUtilitiesDo() {
    #expect(NodeLogic.bytesToUnits(0) == "N/A")
    #expect(NodeLogic.bytesToUnits(.nan) == "N/A")
    #expect(NodeLogic.bytesToUnits(1536) == "1.5KiB")
    #expect(NodeLogic.bytesToUnits(8 * 1024 * 1024 * 1024) == "8.0GiB")
    #expect(NodeLogic.bytesToUnits(1.5 * 1024 * 1024 * 1024, precision: 3) == "1.500GiB")
    #expect(NodeLogic.bytesAligned(512) == "0.5Ki")
    #expect(NodeLogic.bytesAligned(2048) == "2.0Ki")
    #expect(NodeLogic.bytesAligned(.nan) == "N/A")
    #expect(NodeLogic.bytesAligned(3 * 1024 * 1024) == "3.0Mi")
  }

  @Test func countsOnlyThePodsThatHaveNotEnded() {
    let node = F.node()
    let pods = [
      F.pod("a"), F.pod("b", phase: "Succeeded"), F.pod("c", phase: "Failed"), F.pod("d", phase: "Pending"),
      F.pod("e", node: "n2"),
    ]
    #expect(NodeLogic.nonTerminated(pods, on: node).map(\.name) == ["a", "d"])
  }

  @Test func addsUpTheRequestsOfThePods() {
    let pods = [F.pod("a", cpu: "500m", memory: "1Gi"), F.pod("b", cpu: "1", memory: "512Mi"), F.pod("c")]
    let requests = NodeLogic.requests(of: pods)
    #expect(requests.cpu == 1.5)
    #expect(requests.memory == 1.5 * 1024 * 1024 * 1024)
  }

  @Test func readsThePodCapacityFromAllocatableBeforeCapacity() {
    #expect(NodeLogic.podCapacity(F.node()) == 110)
    let onlyCapacity = F.decode(
      Node.self, F.nodeJSON(status: #""capacity":{"pods":"58"},"allocatable":{"cpu":"1"}"#))
    #expect(NodeLogic.podCapacity(onlyCapacity) == 58)
    let none = F.decode(Node.self, F.nodeJSON(status: #""capacity":{}"#))
    #expect(NodeLogic.podCapacity(none) == 0)
  }

  // MARK: Usage cells

  @Test func showsMetricsServerUsageAgainstAllocatableWhenPrometheusHasNone() {
    let usage = NodeLogic.cpuUsage(
      node: F.node(), kubeUsage: 1.9, requests: 1, prometheus: (nil, nil), podsLoaded: true)
    #expect(usage.bar == NodeLogic.Usage.Bar(max: 3.8000000000000003, value: 1.9, secondary: 1))
    #expect(usage.text == "1.90 / 1.00")
    #expect(usage.tooltip == [
      "CPU: 50.00%, cores: 3.80", "Usage: 1.90 cores", "Requests: 1.00 cores (26% of allocatable 3.80)",
    ])
  }

  @Test func prefersPrometheusForTheBarButShowsTheMetricsServerText() {
    let usage = NodeLogic.cpuUsage(
      node: F.node(), kubeUsage: 1, requests: 0, prometheus: (2, 4), podsLoaded: false)
    #expect(usage.bar == NodeLogic.Usage.Bar(max: 4, value: 2, secondary: nil))
    #expect(usage.text == "1.00")
    #expect(usage.tooltip == ["CPU: 50.00%, cores: 4.00", "Usage: 1.00 cores"])
  }

  @Test func showsTheRequestsOfANodeWithoutMetrics() {
    let usage = NodeLogic.cpuUsage(
      node: F.node(), kubeUsage: .nan, requests: 0.5, prometheus: (nil, nil), podsLoaded: true)
    #expect(usage.bar == NodeLogic.Usage.Bar(max: 3.8000000000000003, value: 0, secondary: 0.5))
    #expect(usage.text == "N/A / 0.50")
    #expect(usage.tooltip.first == "Usage: N/A cores")
  }

  @Test func readsNoBarFromANodeThatHasNoCapacity() {
    let node = F.decode(Node.self, F.nodeJSON(status: #""capacity":{}"#))
    let usage = NodeLogic.memoryUsage(node: node, kubeUsage: .nan, requests: 0, prometheus: (nil, nil), podsLoaded: false)
    #expect(usage.bar == nil)
    #expect(usage.text == "N/A")
  }

  @Test func formatsTheMemoryCell() {
    let gib = 1024.0 * 1024 * 1024
    let usage = NodeLogic.memoryUsage(
      node: F.node(), kubeUsage: 3.5 * gib, requests: 2 * gib, prometheus: (nil, nil), podsLoaded: true)
    #expect(usage.bar == NodeLogic.Usage.Bar(max: 7 * gib, value: 3.5 * gib, secondary: 2 * gib))
    #expect(usage.text == "3.5Gi / 2.0Gi")
    #expect(usage.tooltip == [
      "Memory: 50.00%, 3.500GiB", "Usage: 3.500GiB", "Requests: 2.000GiB (29% of allocatable 7.000GiB)",
    ])
  }

  @Test func showsTheDiskOnlyWithPrometheus() {
    #expect(NodeLogic.diskUsage(prometheus: (nil, nil)) == NodeLogic.Usage(bar: nil, text: nil))
    let gib = 1024.0 * 1024 * 1024
    let usage = NodeLogic.diskUsage(prometheus: (10 * gib, 40 * gib))
    #expect(usage.text == "10.0Gi / 40.0Gi")
    #expect(usage.tooltip == ["Disk: 25.00%, 10.000GiB", "Size: 40.000GiB"])
  }

  @Test func showsThePodsAgainstTheCapacity() {
    let node = F.node()
    #expect(NodeLogic.podsUsage(node: node, pods: [], podsLoaded: false) == nil)
    let usage = NodeLogic.podsUsage(node: node, pods: [F.pod("a"), F.pod("b", phase: "Succeeded")], podsLoaded: true)
    #expect(usage?.text == "1 / 110")
    #expect(usage?.tooltip == "Pods: 1 of 110 allocatable (1%)")
    let noCapacity = F.decode(Node.self, F.nodeJSON(status: #""capacity":{}"#))
    let bare = NodeLogic.podsUsage(node: noCapacity, pods: [F.pod("a")], podsLoaded: true)
    #expect(bare?.text == "1")
    #expect(bare?.tooltip == nil)
  }

  @Test func limitsABarToTheWholeWidth() {
    #expect(NodeLogic.Usage.Bar.fraction(5, max: 10) == 0.5)
    #expect(NodeLogic.Usage.Bar.fraction(50, max: 10) == 1)
    #expect(NodeLogic.Usage.Bar.fraction(1, max: 0) == 1)
  }
}

@Suite struct NodeMetricsIndexTests {
  typealias F = NodeFixtures

  @Test func readsTheUsageOfTheMetricsServer() {
    let index = NodeMetricsIndex()
    let metrics = F.decode(
      NodeMetrics.self,
      #"{"metadata":{"name":"n1"},"usage":{"cpu":"250m","memory":"1Gi"}}"#)
    let bare = F.decode(NodeMetrics.self, #"{"metadata":{"name":"n2"}}"#)
    index.replaceKube([metrics, bare])
    #expect(index.usage(of: F.node("n1")) == NodeKubeUsage(cpu: 0.25, memory: 1024 * 1024 * 1024))
    #expect(index.usage(of: F.node("n2")) == NodeKubeUsage(cpu: 0, memory: 0))
    let unknown = index.usage(of: F.node("n3"))
    #expect(unknown.cpu.isNaN && unknown.memory.isNaN)
  }

  @Test func findsAPrometheusSeriesByAnyOfTheThreeLabels() {
    let index = NodeMetricsIndex()
    #expect(index.lastValues(of: F.node("n1"), ["cpuUsage"]).isEmpty)
    index.replacePrometheus(
      NodePrometheusMetrics(series: [
        "cpuUsage": [
          .init(node: "other", value: 9), .init(instance: "n1", value: 1.5),
        ],
        "cpuCapacity": [.init(kubernetesNode: "n1", value: 4)],
      ]))
    #expect(index.lastValues(of: F.node("n1"), ["cpuUsage", "cpuCapacity", "fsUsage"]) == [1.5, 4, 0])
  }
}
