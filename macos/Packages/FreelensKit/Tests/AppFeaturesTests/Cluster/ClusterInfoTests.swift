/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import KubeKit
import Testing

@testable import AppFeatures

/// The cases of `cluster-info-summary.test.ts`.
@Suite struct ClusterInfoSummaryTests {
  typealias Summary = ClusterInfoSummary

  @Test(arguments: [
    ("v1.31.2", 1, 31), ("1.30.0", 1, 30), ("v1.30.4+k3s1", 1, 30), ("v1.29.8-eks-a737599", 1, 29),
  ])
  func readsTheMinorVersion(_ row: (String, Int, Int)) {
    #expect(Summary.parseMinorVersion(row.0) == .init(major: row.1, minor: row.2))
  }

  @Test(arguments: ["unknown", "", "v1"])
  func readsNoVersionFromText(_ text: String) {
    #expect(Summary.parseMinorVersion(text) == nil)
  }

  @Test func findsNoSkewWithinThePolicy() {
    #expect(!Summary.kubeletSkew(kubeletVersions: ["v1.31.2"], apiServerVersion: "v1.31.2").hasSkew)
    #expect(!Summary.kubeletSkew(kubeletVersions: ["v1.31.4"], apiServerVersion: "v1.31.2").hasSkew)
    #expect(!Summary.kubeletSkew(kubeletVersions: ["v1.28.9"], apiServerVersion: "v1.31.2").hasSkew)
    #expect(
      !Summary.kubeletSkew(kubeletVersions: ["v1.31.2", "v1.30.6", "v1.28.9"], apiServerVersion: "v1.31.2").hasSkew)
  }

  @Test func reportsKubeletsOutsideThePolicy() {
    #expect(
      Summary.kubeletSkew(kubeletVersions: ["v1.32.0"], apiServerVersion: "v1.31.2").newerThanApiServer == ["v1.32.0"])
    #expect(
      Summary.kubeletSkew(kubeletVersions: ["v2.0.0"], apiServerVersion: "v1.31.2").newerThanApiServer == ["v2.0.0"])
    #expect(
      Summary.kubeletSkew(kubeletVersions: ["v1.27.3"], apiServerVersion: "v1.31.2").olderThanSupported == ["v1.27.3"])
  }

  @Test func judgesNothingAgainstAnUnknownServerOrAnUnreadableKubelet() {
    #expect(!Summary.kubeletSkew(kubeletVersions: ["v1.40.0"], apiServerVersion: "unknown").hasSkew)
    #expect(!Summary.kubeletSkew(kubeletVersions: ["something"], apiServerVersion: "v1.31.2").hasSkew)
  }

  @Test func describesEachFinding() {
    let skew = Summary.kubeletSkew(kubeletVersions: ["v1.32.0", "v1.31.2", "v1.26.1"], apiServerVersion: "v1.31.2")
    #expect(
      Summary.describe(skew, apiServerVersion: "v1.31.2") == [
        "Kubelet v1.32.0 is newer than the API server (v1.31.2), which is not supported.",
        "Kubelet v1.26.1 is more than 3 minor versions older than the API server (v1.31.2), which is not supported.",
      ])
  }

  @Test func countsDistinctValuesMostCommonFirstTiesInNaturalOrder() {
    let counted = Summary.countDistinct(["v1.30.10", "v1.30.9", "v1.31.0", "v1.31.0", nil, " ", "v1.30.9"])
    #expect(
      counted == [
        .init(value: "v1.30.9", count: 2), .init(value: "v1.31.0", count: 2), .init(value: "v1.30.10", count: 1),
      ])
  }

  @Test func summarizesNoNodes() {
    #expect(Summary.summarize(nodes: [], apiServerVersion: "v1.31.2") == Summary.NodeSummary())
  }

  @Test func countsTheNodesThatAreReady() {
    let summary = Summary.summarize(
      nodes: [
        ClusterFixtures.node("a", ready: "True"), ClusterFixtures.node("b", ready: "False"),
        ClusterFixtures.node("c", ready: "Unknown"), ClusterFixtures.node("d"),
      ], apiServerVersion: "v1.31.2")
    #expect(summary.ready == 1)
    #expect(summary.total == 4)
  }

  @Test func countsControlPlaneNodesByTheCurrentAndTheLegacyRoleLabel() {
    let summary = Summary.summarize(
      nodes: [
        ClusterFixtures.node("cp", labels: ["node-role.kubernetes.io/control-plane": ""]),
        ClusterFixtures.node("master", labels: ["node-role.kubernetes.io/master": ""]),
        ClusterFixtures.node("worker", labels: ["node-role.kubernetes.io/worker": ""]),
        ClusterFixtures.node("plain"),
      ], apiServerVersion: "v1.31.2")
    #expect(summary.controlPlane == 2)
    #expect(summary.workers == 2)
  }

  @Test func countsTheControlPlaneNodesThatTakeWorkloads() {
    let controlPlane = ["node-role.kubernetes.io/control-plane": ""]
    let summary = Summary.summarize(
      nodes: [
        ClusterFixtures.node("schedulable", labels: controlPlane),
        ClusterFixtures.node(
          "tainted", labels: controlPlane, taints: [("node-role.kubernetes.io/control-plane", "NoSchedule")]),
        ClusterFixtures.node(
          "legacy-taint", labels: ["node-role.kubernetes.io/master": ""],
          taints: [("node-role.kubernetes.io/master", "NoSchedule")]),
        ClusterFixtures.node("cordoned", labels: controlPlane, unschedulable: true),
        ClusterFixtures.node("other-taint", labels: controlPlane, taints: [("dedicated", "NoSchedule")]),
      ], apiServerVersion: "v1.31.2")
    #expect(summary.controlPlane == 5)
    #expect(summary.schedulableControlPlane == 2)
  }

  @Test(arguments: [
    (1, 1, 0, "1 control plane (schedulable)"), (3, 0, 5, "3 control plane, 5 workers"),
    (3, 3, 1, "3 control plane (schedulable), 1 worker"), (3, 1, 2, "3 control plane (1 schedulable), 2 workers"),
    (0, 0, 2, "2 workers"),
  ])
  func describesTheRoles(_ row: (Int, Int, Int, String)) {
    var summary = Summary.NodeSummary()
    summary.controlPlane = row.0
    summary.schedulableControlPlane = row.1
    summary.workers = row.2
    #expect(Summary.describeRoles(summary) == row.3)
  }

  @Test func describesNoRolesWithoutNodes() {
    #expect(Summary.describeRoles(Summary.NodeSummary()) == nil)
  }

  @Test func listsTheDistinctKubeletsSystemsPlatformsAndRuntimes() {
    let summary = Summary.summarize(
      nodes: [
        ClusterFixtures.node("a", nodeInfo: ClusterFixtures.linux("v1.31.2")),
        ClusterFixtures.node("b", nodeInfo: ClusterFixtures.linux("v1.31.2")),
        ClusterFixtures.node(
          "c", nodeInfo: ClusterFixtures.linux("v1.30.6", architecture: "arm64", osImage: "Bottlerocket OS 1.26.1")),
      ], apiServerVersion: "v1.31.2")
    #expect(summary.kubeletVersions == [.init(value: "v1.31.2", count: 2), .init(value: "v1.30.6", count: 1)])
    #expect(
      summary.osImages == [.init(value: "Ubuntu 24.04.1 LTS", count: 2), .init(value: "Bottlerocket OS 1.26.1", count: 1)])
    #expect(summary.platforms == [.init(value: "linux/amd64", count: 2), .init(value: "linux/arm64", count: 1)])
    #expect(summary.containerRuntimes == [.init(value: "containerd://1.7.22", count: 3)])
    #expect(!summary.skew.hasSkew)
  }

  @Test func leavesOutWhatANodeDoesNotReport() {
    let summary = Summary.summarize(
      nodes: [ClusterFixtures.node("a", nodeInfo: ["operatingSystem": "linux"]), ClusterFixtures.node("b")],
      apiServerVersion: "unknown")
    #expect(summary.kubeletVersions.isEmpty)
    #expect(summary.osImages.isEmpty)
    #expect(summary.platforms.isEmpty)
    #expect(summary.containerRuntimes.isEmpty)
  }

  @Test func formatsDistinctValues() {
    #expect(Summary.formatDistinct([]) == "unknown")
    #expect(Summary.formatDistinct([.init(value: "v1", count: 3)]) == "v1")
    #expect(Summary.formatDistinct([.init(value: "v1", count: 2), .init(value: "v2", count: 1)]) == "v1 (2), v2 (1)")
  }
}

@Suite struct ClusterIssuesTests {
  @Test func listsTheWarningsOfNodesBeforeThoseOfEvents() {
    let node = ClusterFixtures.node("n1", ready: "False")
    let issues = ClusterIssues.warnings(
      nodes: [node], events: [ClusterFixtures.event(uid: "d1", name: "web", kind: "Deployment")], pods: [])
    #expect(issues.map(\.name) == ["n1", "web"])
    #expect(issues.map(\.kind) == ["Node", "Event"])
    #expect(issues[0].target.selfLink == "/api/v1/nodes/n1")
  }

  @Test func keepsTheLatestWarningOfEachObject() {
    let issues = ClusterIssues.warnings(
      nodes: [],
      events: [
        ClusterFixtures.event(uid: "d1", name: "web", kind: "Deployment", message: "newest"),
        ClusterFixtures.event(uid: "d1", name: "web", kind: "Deployment", message: "older"),
        ClusterFixtures.event(uid: "d2", name: "api", kind: "Deployment", type: "Normal"),
      ], pods: [])
    #expect(issues.map(\.message) == ["newest"])
  }

  @Test func leavesOutWarningsOfPodsThatAreFineOrUnknown() {
    let issues = ClusterIssues.warnings(
      nodes: [],
      events: [
        ClusterFixtures.event(uid: "running", name: "ok", kind: "Pod"),
        ClusterFixtures.event(uid: "pending", name: "stuck", kind: "Pod"),
        ClusterFixtures.event(uid: "important", name: "vip", kind: "Pod"),
        ClusterFixtures.event(uid: "gone", name: "gone", kind: "Pod"),
      ],
      pods: [
        ClusterFixtures.pod(uid: "running", phase: "Running"), ClusterFixtures.pod(uid: "pending", phase: "Pending"),
        ClusterFixtures.pod(uid: "important", phase: "Running", priority: 500_000),
      ])
    #expect(issues.map(\.name).sorted() == ["stuck", "vip"])
  }

  @Test func sortsByObjectAndByTheMostRecentFirst() {
    let issues = ClusterIssues.warnings(
      nodes: [],
      events: [
        ClusterFixtures.event(uid: "1", name: "b-10", kind: "X", created: "2026-01-01T10:00:00Z"),
        ClusterFixtures.event(uid: "2", name: "b-9", kind: "X", created: "2026-01-03T10:00:00Z"),
        ClusterFixtures.event(uid: "3", name: "a", kind: "X", created: "2026-01-02T10:00:00Z"),
      ], pods: [])
    #expect(ClusterIssues.sorted(issues, by: .object, ascending: true).map(\.name) == ["a", "b-9", "b-10"])
    #expect(ClusterIssues.sorted(issues, by: .object, ascending: false).map(\.name) == ["b-10", "b-9", "a"])
    #expect(ClusterIssues.sorted(issues, by: .age, ascending: true).map(\.name) == ["b-9", "a", "b-10"])
  }
}
