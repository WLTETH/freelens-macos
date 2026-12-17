/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import DesignSystem
import Foundation
import KubeKit
import Testing

@testable import AppFeatures

@MainActor
@Suite struct WorkloadOverviewTests {
  typealias F = WorkloadFixtures
  typealias Logic = WorkloadOverviewLogic

  func summaries(
    pods: [Pod] = [], deployments: [Deployment] = [], daemonSets: [DaemonSet] = [], statefulSets: [StatefulSet] = [],
    replicaSets: [ReplicaSet] = [], jobs: [Job] = [], cronJobs: [CronJob] = [],
    shows: (String, String) -> Bool = { _, _ in true }
  ) -> [WorkloadStatusSummary] {
    Logic.summaries(
      pods: pods, deployments: deployments, daemonSets: daemonSets, statefulSets: statefulSets,
      replicaSets: replicaSets,
      jobs: jobs, cronJobs: cronJobs, shows: shows)
  }

  @Test func showsACardPerKindInTheOrderOfElectron() {
    let cards = summaries()
    #expect(
      cards.map(\.title) == ["Pods", "Deployments", "DaemonSets", "StatefulSets", "ReplicaSets", "Jobs", "CronJobs"])
    #expect(
      cards.map(\.path) == [
        "/pods", "/deployments", "/daemonsets", "/statefulsets", "/replicasets", "/jobs", "/cronjobs",
      ])
    #expect(cards.allSatisfy { $0.total == 0 && $0.statuses.isEmpty })
  }

  @Test func leavesOutTheKindsTheUserMayNotList() {
    let cards = summaries { name, group in !(name == "jobs" && group == "batch") && name != "pods" }
    #expect(cards.map(\.title) == ["Deployments", "DaemonSets", "StatefulSets", "ReplicaSets", "CronJobs"])
  }

  @Test func countsThePodsByStatusFromHealthyToBroken() {
    let pods = [
      F.pod("a", phase: "Failed"), F.pod("b"), F.pod("c"), F.pod("d", phase: "Pending"),
      F.pod("e", phase: "Succeeded"),
    ]
    let card = summaries(pods: pods)[0]
    #expect(card.total == 5)
    #expect(card.statuses.map(\.label) == ["Running", "Succeeded", "Pending", "Failed"])
    #expect(card.statuses.map(\.count) == [2, 1, 1, 1])
    #expect(card.statuses.map(\.tone) == [.ok, .success, .warning, .error])
    #expect(card.statuses.map(\.health) == [.healthy, .healthy, .neutral, .failing])
  }

  @Test func countsADeploymentByTheWorstStatusOfItsPods() {
    let pods = [F.pod("a"), F.pod("b", phase: "Pending")]
    let healthy = F.deployment("healthy", uid: "d1")
    let pending = F.decode(
      Deployment.self,
      #"{"metadata":{"name":"p","namespace":"default","uid":"d2"},"spec":{"template":{"metadata":{"labels":{"app":"web"}}}}}"#
    )
    let idle = F.decode(
      Deployment.self,
      #"{"metadata":{"name":"i","namespace":"default","uid":"d3"},"spec":{"template":{"metadata":{"labels":{"app":"none"}}}}}"#
    )
    let card = summaries(pods: pods, deployments: [healthy, pending, idle])[1]
    #expect(card.total == 3)
    // `healthy` and `pending` both match the pods, which include a pending one; `idle` has no pods.
    #expect(card.statuses.map(\.label) == ["Running", "Pending"])
    #expect(card.statuses.map(\.count) == [1, 2])
  }

  @Test func countsAWorkloadByTheOwnerOfItsPods() {
    let pods = [F.pod("a", owner: "ds-1", phase: "Failed"), F.pod("b", owner: "ds-2")]
    let sets = [F.daemonSet("one", uid: "ds-1"), F.daemonSet("two", uid: "ds-2")]
    let card = summaries(pods: pods, daemonSets: sets)[2]
    #expect(card.statuses.map(\.label) == ["Running", "Failed"])
    #expect(card.statuses.map(\.count) == [1, 1])
    let statefulCard = summaries(pods: pods, statefulSets: [F.statefulSet("db", uid: "ds-1")])[3]
    #expect(statefulCard.statuses.map(\.label) == ["Failed"])
    let replicaCard = summaries(pods: pods, replicaSets: [F.replicaSet("rs", uid: "ds-2")])[4]
    #expect(replicaCard.statuses.map(\.label) == ["Running"])
  }

  @Test func countsAJobByTheStatusOfItsPods() {
    let pods = [
      F.pod("a", owner: "j1", phase: "Succeeded"), F.pod("b", owner: "j2", phase: "Failed"),
      F.pod("c", owner: "j3", phase: "Pending"), F.pod("d", owner: "j4"),
    ]
    let jobs = ["j1", "j2", "j3", "j4", "j5"].map { F.job($0, uid: $0) }
    let card = summaries(pods: pods, jobs: jobs)[5]
    #expect(card.total == 5)
    // A job without pods counts as succeeded.
    #expect(
      Dictionary(uniqueKeysWithValues: card.statuses.map { ($0.label, $0.count) }) == [
        "Running": 1, "Succeeded": 2, "Pending": 1, "Failed": 1,
      ])
    #expect(card.statuses.map(\.label) == ["Running", "Succeeded", "Pending", "Failed"])
  }

  @Test func countsCronJobsAsScheduledOrSuspended() {
    let card = summaries(cronJobs: [F.cronJob("a"), F.cronJob("b", suspend: true), F.cronJob("c", suspend: false)])[6]
    #expect(card.statuses.map(\.label) == ["Scheduled", "Suspended"])
    #expect(card.statuses.map(\.count) == [2, 1])
    #expect(card.statuses.map(\.tone) == [.ok, .warning])
  }

  @Test func dropsTheStatusesItDoesNotKnowAndThoseWithoutItems() {
    let entries = Logic.entries([
      ("Weird", 3), ("running", 0), ("Terminated", 2), ("RUNNING", 1), ("unknown", 4), ("evicted", 1),
    ])
    #expect(entries.map(\.label) == ["Running", "Terminated", "Unknown", "Evicted"])
    #expect(entries.map(\.count) == [1, 2, 4, 1])
    #expect(entries.map(\.tone) == [.ok, .terminated, .vague, .error])
  }

  @Test func saysWhereThereAreNoItems() {
    #expect(Logic.emptyText(namespaceCount: 0, selectedAll: false) == "None in any namespace")
    #expect(Logic.emptyText(namespaceCount: 3, selectedAll: true) == "None in any namespace")
    #expect(Logic.emptyText(namespaceCount: 1, selectedAll: false) == "None in this namespace")
    #expect(Logic.emptyText(namespaceCount: 2, selectedAll: false) == "None in these namespaces")
  }

  @Test func writesThePercentOfACardRow() {
    #expect(WorkloadStatusCard.percent(1, of: 3) == "33%")
    #expect(WorkloadStatusCard.percent(2, of: 3) == "67%")
    #expect(WorkloadStatusCard.percent(0, of: 0) == "—")
  }

  @Test func countsOnlyTheObjectsOfTheSelectedNamespaces() async {
    let model = WorkloadsOverviewModel()
    #expect(model.summaries(filter: NamespaceFilter()) { _, _ in true }.count == 7)
    #expect(model.events(filter: NamespaceFilter()).isEmpty)
    #expect(model.loadErrors.isEmpty)
  }

  @Test func watchesTheStoresOfEveryKindItCounts() async {
    let transport = ScriptedTransport { request in
      let path = String(request.path.dropFirst(KubeClient.apiBase.count).prefix { $0 != "?" })
      switch path {
      case "/apis/batch":
        return (
          200,
          #"{"preferredVersion":{"groupVersion":"batch/v1","version":"v1"},"versions":[{"groupVersion":"batch/v1","version":"v1"}]}"#
        )
      case "/apis/batch/v1":
        return (200, #"{"resources":[{"name":"jobs"},{"name":"cronjobs"}]}"#)
      default:
        let items = path.hasSuffix("/deployments") ? WorkloadFixtures.deploymentJSON("web") : ""
        return (200, #"{"kind":"List","apiVersion":"v1","metadata":{"resourceVersion":"1"},"items":[\#(items)]}"#)
      }
    }
    let session = ResourceKitFixtures.session(transport: transport)
    let model = WorkloadsOverviewModel()
    let task = Task { await model.run(session: session) }
    await waitUntilLoaded { transport.requests.filter { $0.path.contains("watch=1") }.count == 8 }
    let listed = transport.requests.filter { !$0.path.contains("watch=1") }.map {
      String($0.path.split(separator: "?")[0])
    }
    for plural in ["pods", "deployments", "daemonsets", "statefulsets", "replicasets", "jobs", "cronjobs", "events"] {
      #expect(listed.contains { $0.hasSuffix("/namespaces/default/\(plural)") }, "\(plural) was not listed")
    }
    await waitUntilLoaded { !model.deployments.items.isEmpty }
    let cards = model.summaries(filter: session.selection.filter) { _, _ in true }
    #expect(cards[1].total == 1)
    task.cancel()
    await task.value
    session.stop()
  }

  @Test func showsTheLatestTenEvents() {
    #expect(WorkloadEventsSection.limit == 10)
  }
}
