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
@Suite struct WorkloadRegistrationTests {
  @Test func registersTheOverviewAndEveryWorkloadList() {
    let resources = ClusterResources(
      registrations: ClusterResourcePages.all.flatMap { $0 }, notifications: nil,
      defaults: ResourceKitFixtures.defaults())
    for path in [
      "/workloads", "/deployments", "/daemonsets", "/statefulsets", "/replicasets", "/replication-controllers", "/jobs",
      "/cronjobs",
    ] {
      #expect(resources.page(for: path) != nil, "no page at \(path)")
    }
    #expect(WorkloadsResources.registrations.count == 8)
  }

  @Test func registersTheKindsForTheDetailsPanel() throws {
    let resources = ClusterResources(
      registrations: ClusterResourcePages.all.flatMap { $0 }, notifications: nil,
      defaults: ResourceKitFixtures.defaults())
    let selfLinks = [
      "/apis/apps/v1/namespaces/default/deployments/web", "/apis/apps/v1/namespaces/default/daemonsets/a",
      "/apis/apps/v1/namespaces/default/statefulsets/a", "/apis/apps/v1/namespaces/default/replicasets/a",
      "/api/v1/namespaces/default/replicationcontrollers/a", "/apis/batch/v1/namespaces/default/jobs/a",
      "/apis/batch/v1/namespaces/default/cronjobs/a",
    ]
    for selfLink in selfLinks {
      let link = try #require(ResourceLink(selfLink), "no link for \(selfLink)")
      #expect(resources.kind(for: link) != nil, "no kind for \(selfLink)")
    }
  }

  @Test func namesTheTablesAsElectronDoes() {
    #expect(DeploymentsResources.list.tableId == "workload_deployments")
    #expect(DaemonSetsResources.list.tableId == "workload_daemonsets")
    #expect(StatefulSetsResources.list.tableId == "workload_statefulsets")
    #expect(ReplicaSetsResources.list.tableId == "workload_replicasets")
    #expect(ReplicationControllersResources.list.tableId == "workload_replication_controllers")
    #expect(JobsResources.list.tableId == "workload_jobs")
    #expect(CronJobsResources.list.tableId == "workload_cronjobs")
    #expect(DeploymentsResources.list.title == "Deployments")
    #expect(DaemonSetsResources.list.title == "Daemon Sets")
    #expect(StatefulSetsResources.list.title == "Stateful Sets")
    #expect(ReplicaSetsResources.list.title == "Replica Sets")
    #expect(ReplicationControllersResources.list.title == "Replication Controllers")
    #expect(JobsResources.list.title == "Jobs")
    #expect(CronJobsResources.list.title == "Cron Jobs")
    #expect(DeploymentsResources.list.searchPrompt == "Search Deployments...")
  }
}

@MainActor
@Suite struct WorkloadColumnTests {
  typealias F = WorkloadFixtures
  let context = ResourceKitFixtures.context(session: ResourceKitFixtures.session(), page: "/deployments")

  func columns<T: KubeModel>(_ list: ResourceList<T>) -> [(id: String, title: String)] {
    list.columns(context).map { ($0.id, $0.title) }
  }

  func key<T: KubeModel>(_ list: ResourceList<T>, _ id: String, _ object: T) -> SortKey? {
    list.columns(context).first { $0.id == id }?.sortKey?(object)
  }

  @Test func listsTheColumnsOfDeployments() {
    let columns = columns(DeploymentsResources.list)
    #expect(
      columns.map(\.id) == [
        "name", "namespace", "replicas", "ready", "desired", "updated", "available", "age", "condition",
      ])
    #expect(
      columns.map(\.title) == [
        "Name", "Namespace", "Replicas", "Ready", "Desired", "Updated", "Available", "Age", "Conditions",
      ])
    #expect(DeploymentsResources.list.defaultHiddenColumns == ["replicas"])
    #expect(DeploymentsResources.list.isConfigurable)
  }

  @Test func sortsDeploymentsByTheKeysOfElectron() {
    let list = DeploymentsResources.list
    let deployment = F.deployment()
    #expect(key(list, "name", deployment) == .text("web"))
    #expect(key(list, "namespace", deployment) == .text("default"))
    #expect(key(list, "replicas", deployment) == .number(2_000_003))
    #expect(key(list, "ready", deployment) == .number(2))
    #expect(key(list, "desired", deployment) == .number(3))
    #expect(key(list, "updated", deployment) == .number(3))
    #expect(key(list, "available", deployment) == .number(2))
    #expect(key(list, "condition", deployment) == .text("Available"))
    #expect(key(list, "age", deployment) != nil)
    let bare = F.deployment(replicas: 0, status: "{}")
    #expect(key(list, "ready", bare) == .number(0))
    #expect(key(list, "condition", bare) == .text(""))
  }

  @Test func searchesDeploymentsByTheirFieldsAndConditions() {
    let filters = DeploymentsResources.list.searchFilters
    let deployment = F.deployment()
    #expect(filters.count == 2)
    #expect(filters[0](deployment).contains("web"))
    #expect(filters[1](deployment) == ["Available"])
  }

  @Test func listsTheColumnsOfDaemonSets() {
    let list = DaemonSetsResources.list
    #expect(
      columns(list).map(\.id) == [
        "name", "namespace", "desired", "current", "ready", "updated", "available", "labels", "age",
      ])
    #expect(columns(list).map(\.title).contains("Node Selector"))
    let daemonSet = F.daemonSet()
    #expect(key(list, "desired", daemonSet) == .number(3))
    #expect(key(list, "current", daemonSet) == .number(3))
    #expect(key(list, "ready", daemonSet) == .number(2))
    #expect(key(list, "updated", daemonSet) == .number(3))
    #expect(key(list, "available", daemonSet) == .number(2))
    #expect(key(list, "labels", daemonSet) == nil)
    // A daemon set without a status sorts as nothing, as `undefined` does.
    #expect(key(list, "ready", F.daemonSet(status: "{}")) == SortKey.none)
    #expect(list.searchFilters[1](daemonSet) == ["tier=infra"])
  }

  @Test func listsTheColumnsOfStatefulSets() {
    let list = StatefulSetsResources.list
    #expect(columns(list).map(\.id) == ["name", "namespace", "ready", "desired", "age"])
    #expect(key(list, "ready", F.statefulSet()) == .number(1))
    #expect(key(list, "ready", F.statefulSet(ready: nil)) == SortKey.none)
    #expect(key(list, "desired", F.statefulSet(replicas: 4)) == .number(4))
  }

  @Test func listsTheColumnsOfReplicaSets() {
    let list = ReplicaSetsResources.list
    #expect(columns(list).map(\.id) == ["name", "namespace", "desired", "current", "ready", "age"])
    let replicaSet = F.replicaSet()
    #expect(key(list, "desired", replicaSet) == .number(3))
    // Current is the available replicas, as `getCurrent()` says.
    #expect(key(list, "current", replicaSet) == .number(2))
    #expect(key(list, "ready", replicaSet) == .number(1))
  }

  @Test func listsTheColumnsOfReplicationControllers() {
    let list = ReplicationControllersResources.list
    #expect(columns(list).map(\.id) == ["name", "namespace", "desired", "current", "ready", "selector"])
    #expect(columns(list).map(\.title) == ["Name", "Namespace", "Desired", "Current", "Ready", "Selector"])
    let controller = F.replicationController()
    #expect(key(list, "desired", controller) == .number(3))
    #expect(key(list, "current", controller) == .number(2))
    #expect(key(list, "ready", controller) == .number(1))
    #expect(key(list, "selector", controller) == .list([.text("app=web")]))
    #expect(list.searchFilters[1](controller) == ["app=web"])
    // The cells show what their titles say: the replicas wanted, then the replicas of the status.
    #expect(ReplicationControllersResources.desiredText(controller) == "3")
    #expect(ReplicationControllersResources.currentText(controller) == "2")
    #expect(ReplicationControllersResources.currentText(F.replicationController(current: nil)) == "0")
    let unready = F.replicationController(current: nil)
    #expect(key(list, "current", unready) == SortKey.none)
  }

  @Test func listsTheColumnsOfJobs() {
    let list = JobsResources.list
    #expect(
      columns(list).map(\.id) == [
        "name", "namespace", "resumed", "status", "succeeded", "completions", "parallelism", "duration", "age",
      ])
    let job = F.job(conditions: #"{"type":"Complete","status":"True"}"#)
    #expect(key(list, "resumed", job) == .text("true"))
    #expect(key(list, "resumed", F.job(suspend: true)) == .text("false"))
    #expect(key(list, "status", job) == .text("Complete"))
    #expect(key(list, "succeeded", job) == .number(1))
    #expect(key(list, "completions", job) == .number(2))
    #expect(key(list, "parallelism", job) == .number(1))
    #expect(key(list, "duration", job) == .number(300))
  }

  @Test func listsTheColumnsOfCronJobs() {
    let list = CronJobsResources.list
    #expect(
      columns(list).map(\.id) == [
        "name", "namespace", "schedule", "timezone", "resumed", "active", "last-schedule", "age",
      ])
    #expect(columns(list).map(\.title)[6] == "Last schedule")
    let cron = F.cronJob()
    // The schedule does not sort in the Electron list; the timezone sorts by its text.
    #expect(key(list, "schedule", cron) == nil)
    #expect(key(list, "timezone", cron) == .text("UTC"))
    #expect(key(list, "resumed", cron) == .text("true"))
    #expect(key(list, "resumed", F.cronJob(suspend: true)) == .text("false"))
    #expect(key(list, "active", cron) == .number(0))
    #expect(key(list, "last-schedule", cron) == .number(0))
    #expect(list.searchFilters[1](cron) == ["0 0 * * *"])
  }
}

@MainActor
@Suite struct WorkloadDetailPartTests {
  typealias F = WorkloadFixtures

  @Test func sortsTheTolerationsByTheColumnsElectronSorts() {
    let tolerations = F.decode(
      [Toleration].self,
      #"[{"key":"b","operator":"Equal","effect":"NoExecute","value":"1","tolerationSeconds":30},{"key":"a","operator":"Exists","effect":"NoSchedule"}]"#
    )
    #expect(WorkloadTolerationColumn.sorted(tolerations, by: nil).map(\.key) == ["b", "a"])
    #expect(WorkloadTolerationColumn.sorted(tolerations, by: .key).map(\.key) == ["a", "b"])
    #expect(WorkloadTolerationColumn.sorted(tolerations, by: .operator).map(\.key) == ["b", "a"])
    #expect(WorkloadTolerationColumn.sorted(tolerations, by: .effect).map(\.key) == ["b", "a"])
    #expect(WorkloadTolerationColumn.sorted(tolerations, by: .seconds).map(\.key) == ["a", "b"])
    #expect(WorkloadTolerationColumn.sorted(tolerations, by: .value).map(\.key) == ["b", "a"])
  }

  @Test func writesThePortsOfAPod() {
    let ports = WorkloadPodColumn.ports(of: F.pod("a"))
    #expect(ports.label == "80")
    #expect(ports.tooltip == "http:80/TCP")
    #expect(
      WorkloadPodColumn.ports(of: F.decode(Pod.self, #"{"metadata":{"name":"x"},"spec":{"containers":[]}}"#)).label
        == "-")
  }

  @Test func sortsThePodsOfAWorkload() {
    let pods = [F.pod("b"), F.pod("a")]
    #expect(WorkloadPodColumn.sorted(pods, by: .name).map(\.name) == ["a", "b"])
    #expect(WorkloadPodColumn.sorted(pods, by: .status).map(\.name) == ["b", "a"])
    #expect(WorkloadPodColumn.allCases.filter(\.isSortable) == [.name, .node, .namespace, .cpu, .memory])
  }

  @Test func sortsThePodsOfAWorkloadByTheUsageFromTheMetricsIndex() {
    let pods = [F.pod("a"), F.pod("b"), F.pod("c")]
    let index = PodMetricsIndex()
    index.replace([
      F.decode(
        PodMetrics.self,
        #"{"metadata":{"name":"a","namespace":"default"},"containers":[{"name":"c","usage":{"cpu":"100m","memory":"64Mi"}}]}"#
      ),
      F.decode(
        PodMetrics.self,
        #"{"metadata":{"name":"b","namespace":"default"},"containers":[{"name":"c","usage":{"cpu":"500m","memory":"8Mi"}}]}"#
      ),
    ])
    // The pod without metrics counts as 0, as in Electron.
    #expect(WorkloadPodColumn.sorted(pods, by: .cpu, direction: .desc, index: index).map(\.name) == ["b", "a", "c"])
    #expect(WorkloadPodColumn.sorted(pods, by: .memory, direction: .desc, index: index).map(\.name) == ["a", "b", "c"])
    #expect(WorkloadPodColumn.sorted(pods, by: .cpu, direction: .asc, index: index).map(\.name) == ["c", "a", "b"])
    #expect(WorkloadPodColumn.cpu.isUsage && WorkloadPodColumn.memory.isUsage && !WorkloadPodColumn.name.isUsage)
  }

  @Test func findsTheReplicaSetsOfADeploymentByUid() {
    let deployment = F.deployment(uid: "dep")
    let sets = [F.replicaSet("a", owner: "dep"), F.replicaSet("b", owner: "other"), F.replicaSet("c")]
    #expect(DeploymentReplicaSets.replicaSets(of: deployment, in: sets).map(\.name) == ["a"])
  }

  @Test func ordersTheRevisionsOfADeployment() {
    let sets = [
      F.replicaSet("b", created: "2026-01-02T10:00:00Z"), F.replicaSet("a", created: "2026-01-03T10:00:00Z"),
      F.replicaSet("c", created: "2026-01-01T10:00:00Z"),
    ]
    let counts = ["a": 1, "b": 5, "c": 3]
    func order(_ column: DeploymentReplicaSets.Column) -> [String] {
      DeploymentReplicaSets.sorted(sets, by: column, podCount: { counts[$0.name] ?? 0 }).map(\.name)
    }
    #expect(order(.pods) == ["b", "c", "a"])
    #expect(order(.name) == ["a", "b", "c"])
    #expect(order(.age) == ["c", "b", "a"])
  }

  @Test func readsTheReplicasOfAReplicaSet() {
    #expect(ReplicaSetDetailsSection.replicasText(F.replicaSet()) == "2 current / 3 desired")
  }
}
