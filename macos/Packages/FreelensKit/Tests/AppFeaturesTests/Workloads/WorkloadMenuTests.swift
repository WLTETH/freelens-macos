/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import DesignSystem
import Foundation
import KubeKit
import Testing

@testable import AppFeatures

/// The item of a menu with an id.
@MainActor
func item(_ id: String, in items: [ObjectMenuItem]) throws -> ObjectMenuItem {
  guard let found = items.first(where: { $0.id == id }) else { throw WorkloadTestError.noItem(id) }
  return found
}

enum WorkloadTestError: Error {
  case noItem(String)
  case noQuestion
}

/// The text of the question the menu asked.
@MainActor
func question(_ context: ResourceContext) throws -> String {
  guard let request = context.confirm.request else { throw WorkloadTestError.noQuestion }
  return String(request.message.characters)
}

/// A cluster that answers the discovery of the batch group and the scale of a workload.
func workloadCluster(replicas: Int = 4) -> ScriptedTransport {
  ScriptedTransport { request in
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
      if path.hasSuffix("/scale") {
        return (200, #"{"spec":{"replicas":\#(replicas)},"status":{"replicas":\#(replicas)}}"#)
      }
      if path.contains("/cronjobs/") {
        // A job template with fields the models of the app do not have.
        return (
          200,
          #"{"apiVersion":"batch/v1","kind":"CronJob","metadata":{"name":"nightly","namespace":"default"},"spec":{"schedule":"* * * * *","jobTemplate":{"spec":{"completions":1,"template":{"spec":{"containers":[{"name":"c","image":"nginx","volumeDevices":[{"name":"raw","devicePath":"/dev/raw"}]}],"dnsConfig":{"nameservers":["1.1.1.1"]},"schedulingGates":[{"name":"gate"}],"hostUsers":false,"restartPolicy":"Never"}}}}}}"#
        )
      }
      return (200, #"{"metadata":{}}"#)
    }
  }
}

@MainActor
@Suite struct WorkloadMenuTests {
  typealias F = WorkloadFixtures

  func context(_ transport: ScriptedTransport = workloadCluster()) -> ResourceContext {
    ResourceKitFixtures.context(session: ResourceKitFixtures.session(transport: transport))
  }

  func titles<T: KubeModel>(_ kind: ResourceKind<T>, _ object: T, _ context: ResourceContext) -> [String] {
    kind.menu(for: object, context: context).map(\.title)
  }

  @Test func offersScaleAndRestartOnDeployments() {
    let context = context()
    #expect(titles(DeploymentsResources.kind, F.deployment(), context) == ["Scale", "Restart", "Delete"])
  }

  @Test func offersLogsOnceTheDockProvidesThem() {
    let context = context()
    context.actions.logs = { _, _ in }
    context.actions.edit = { _ in }
    #expect(
      titles(DeploymentsResources.kind, F.deployment(), context) == ["Logs", "Scale", "Restart", "Edit", "Delete"])
    #expect(titles(DaemonSetsResources.kind, F.daemonSet(), context) == ["Logs", "Restart", "Edit", "Delete"])
    #expect(
      titles(StatefulSetsResources.kind, F.statefulSet(), context) == ["Logs", "Scale", "Restart", "Edit", "Delete"])
    #expect(titles(ReplicaSetsResources.kind, F.replicaSet(), context) == ["Logs", "Scale", "Edit", "Delete"])
    #expect(titles(JobsResources.kind, F.job(), context) == ["Logs", "Suspend", "Edit", "Delete"])
    #expect(titles(CronJobsResources.kind, F.cronJob(), context) == ["Trigger", "Suspend", "Edit", "Delete"])
    #expect(titles(ReplicationControllersResources.kind, F.replicationController(), context) == ["Edit", "Delete"])
  }

  @Test func offersResumeOnASuspendedJobAndCronJob() {
    let context = context()
    #expect(titles(JobsResources.kind, F.job(suspend: true), context) == ["Resume", "Delete"])
    #expect(titles(CronJobsResources.kind, F.cronJob(suspend: true), context) == ["Trigger", "Resume", "Delete"])
    #expect(titles(JobsResources.kind, F.job(suspend: false), context) == ["Suspend", "Delete"])
  }

  @Test func opensTheLogsOfTheWorkload() throws {
    let context = context()
    var opened: [(ResourceObjectRef, String?)] = []
    context.actions.logs = { opened.append(($0, $1)) }
    let items = DeploymentsResources.kind.menu(for: F.deployment(), context: context)
    try item("workload-logs", in: items).action()
    #expect(opened.count == 1)
    #expect(opened[0].0.kind == "Deployment")
    #expect(opened[0].0.name == "web")
    #expect(opened[0].0.namespace == "default")
    #expect(opened[0].1 == nil)
  }

  @Test func asksBeforeItRestartsAndThenPatchesThePodTemplate() async throws {
    let transport = workloadCluster()
    let context = context(transport)
    let items = DeploymentsResources.kind.menu(for: F.deployment(), context: context)
    try item("workload-restart", in: items).action()
    #expect(try question(context) == "Are you sure you want to restart deployment web?")
    #expect(context.confirm.request?.labelOk == "Restart")
    #expect(transport.writes.isEmpty)
    await context.confirm.confirmRequest()
    let patch = try #require(transport.writes.first)
    #expect(transport.writes.count == 1)
    #expect(patch.method == "PATCH")
    #expect(patch.path.hasSuffix("/apis/apps/v1/namespaces/default/deployments/web"))
    #expect(patch.headers["Content-Type"] == "application/strategic-merge-patch+json")
    let body = String(decoding: try #require(patch.body), as: UTF8.self)
    #expect(body.contains("kubectl.kubernetes.io/restartedAt"))
  }

  @Test func restartsDaemonSetsAndStatefulSetsWithTheirKindInTheQuestion() async throws {
    let transport = workloadCluster()
    let context = context(transport)
    try item("workload-restart", in: DaemonSetsResources.kind.menu(for: F.daemonSet(), context: context)).action()
    #expect(try question(context) == "Are you sure you want to restart DaemonSet agent?")
    await context.confirm.confirmRequest()
    try item("workload-restart", in: StatefulSetsResources.kind.menu(for: F.statefulSet(), context: context)).action()
    #expect(try question(context) == "Are you sure you want to restart StatefulSet db?")
    await context.confirm.confirmRequest()
    #expect(
      transport.writes.map(\.path).map { $0.split(separator: "/").suffix(2).joined(separator: "/") } == [
        "daemonsets/agent", "statefulsets/db",
      ])
  }

  @Test func cancellingTheQuestionSendsNothing() async throws {
    let transport = workloadCluster()
    let context = context(transport)
    try item("workload-restart", in: DeploymentsResources.kind.menu(for: F.deployment(), context: context)).action()
    await context.confirm.cancelRequest()
    #expect(transport.writes.isEmpty)
  }

  @Test func suspendsAJobAfterAskingAndResumesASuspendedOne() async throws {
    let transport = workloadCluster()
    let context = context(transport)
    try item("workload-suspend", in: JobsResources.kind.menu(for: F.job(), context: context)).action()
    #expect(try question(context) == "Suspend Job batch?")
    #expect(context.confirm.request?.labelOk == "Suspend")
    await context.confirm.confirmRequest()
    try item("workload-resume", in: JobsResources.kind.menu(for: F.job(suspend: true), context: context)).action()
    #expect(try question(context) == "Resume Job batch?")
    await context.confirm.confirmRequest()
    let bodies = transport.writes.map { String(decoding: $0.body ?? Data(), as: UTF8.self) }
    #expect(bodies == [#"{"spec":{"suspend":true}}"#, #"{"spec":{"suspend":false}}"#])
    #expect(transport.writes[0].path.hasSuffix("/apis/batch/v1/namespaces/default/jobs/batch"))
    #expect(transport.writes[0].headers["Content-Type"] == "application/strategic-merge-patch+json")
  }

  @Test func suspendsACronJob() async throws {
    let transport = workloadCluster()
    let context = context(transport)
    try item("workload-suspend", in: CronJobsResources.kind.menu(for: F.cronJob(), context: context)).action()
    #expect(try question(context) == "Suspend CronJob nightly?")
    await context.confirm.confirmRequest()
    #expect(transport.writes.count == 1)
    #expect(transport.writes[0].path.hasSuffix("/apis/batch/v1/namespaces/default/cronjobs/nightly"))
  }

  @Test func showsAFailedRestartAsAnError() async throws {
    let transport = ScriptedTransport { _ in (500, #"{"message":"boom"}"#) }
    let notifications = NotificationStore()
    let session = ResourceKitFixtures.session(transport: transport)
    let resources = ClusterResources(
      registrations: [], notifications: notifications, defaults: ResourceKitFixtures.defaults())
    let context = ResourceContext(
      clusterId: "c1", page: "/deployments", session: session,
      frame: ClusterFrameModel(defaults: ResourceKitFixtures.defaults()),
      resources: resources, navigate: { _ in })
    try item("workload-restart", in: DeploymentsResources.kind.menu(for: F.deployment(), context: context)).action()
    await context.confirm.confirmRequest()
    #expect(notifications.notifications.count == 1)
  }
}

@MainActor
@Suite struct WorkloadScaleTests {
  typealias F = WorkloadFixtures

  func model(
    current: Int = 3, scaled: @escaping @MainActor (Int) -> Void = { _ in }, fails: Bool = false
  ) -> WorkloadScaleModel {
    WorkloadScaleModel(
      kindName: "Deployment", name: "web", loadReplicas: { current },
      scale: { replicas in
        if fails { throw KubeError.http(500) }
        scaled(replicas)
      })
  }

  @Test func startsAtTheCurrentScale() async {
    let model = model(current: 3)
    #expect(!model.isReady)
    await model.load()
    #expect(model.isReady)
    #expect(model.currentReplicas == 3)
    #expect(model.desiredReplicas == 3)
    #expect(model.scaleMax == 100)
  }

  @Test func staysNotReadyWhenTheReplicasCannotBeRead() async {
    let model = WorkloadScaleModel(
      kindName: "Deployment", name: "web", loadReplicas: { throw KubeError.http(404) }, scale: { _ in })
    await model.load()
    #expect(!model.isReady)
    #expect(model.error != nil)
  }

  @Test func stepsWithinTheLimits() async {
    let model = model(current: 1)
    await model.load()
    model.up()
    #expect(model.desiredReplicas == 2)
    for _ in 0..<10 { model.down() }
    #expect(model.desiredReplicas == 0)
    for _ in 0..<120 { model.up() }
    #expect(model.desiredReplicas == 100)
    #expect(model.showsWarning)
  }

  @Test func raisesTheLimitAboveFiftyReplicas() async {
    let model = model(current: 80)
    await model.load()
    #expect(model.scaleMax == 160)
    for _ in 0..<100 { model.up() }
    #expect(model.desiredReplicas == 160)
    #expect(!model.showsWarning)
  }

  @Test func scalesOnlyWhenTheNumberChanged() async {
    var scaled: [Int] = []
    let model = model(current: 3, scaled: { scaled.append($0) })
    await model.load()
    #expect(await model.scale())
    #expect(scaled.isEmpty)
    model.up()
    #expect(await model.scale())
    #expect(scaled == [4])
  }

  @Test func keepsTheDialogOpenWhenTheScaleFails() async {
    let model = model(current: 3, fails: true)
    await model.load()
    model.up()
    #expect(!(await model.scale()))
    #expect(model.error == "HTTP 500")
  }

  @Test func readsAndSetsTheScaleOfTheWorkload() async throws {
    let transport = workloadCluster(replicas: 4)
    let session = ResourceKitFixtures.session(transport: transport)
    let deployment = F.deployment()
    #expect(try await WorkloadActions.currentReplicas(of: deployment, client: session.client) == 4)
    try await WorkloadActions.scale(deployment, to: 7, client: session.client)
    let patch = try #require(transport.writes.first)
    #expect(patch.path.hasSuffix("/apis/apps/v1/namespaces/default/deployments/web/scale"))
    #expect(patch.headers["Content-Type"] == "application/merge-patch+json")
    let body = String(decoding: try #require(patch.body), as: UTF8.self)
    #expect(body == #"{"spec":{"replicas":7}}"#)
  }

  @Test func scalesTheReplicationControllerWhenTheSliderIsReleased() async {
    var scaled: [Int] = []
    let model = ReplicationControllerScaleModel(replicas: 3) { scaled.append($0) }
    model.sliderValue = 8
    await model.commit()
    #expect(scaled == [8])
    #expect(!model.isDisabled)
    #expect(model.error == nil)
  }

  @Test func putsTheSliderBackWhenTheScaleOfAReplicationControllerFails() async {
    let model = ReplicationControllerScaleModel(replicas: 3) { _ in throw KubeError.http(403) }
    model.sliderValue = 8
    await model.commit()
    #expect(model.sliderValue == 3)
    #expect(model.error == "HTTP 403")
    model.sync(to: 5)
    #expect(model.sliderValue == 5)
  }
}

@MainActor
@Suite struct WorkloadTriggerTests {
  typealias F = WorkloadFixtures

  @Test func suggestsAJobNameFromTheCronJob() {
    let model = WorkloadTriggerModel(cronJobName: "nightly", suffix: "abc12") { _ in }
    #expect(model.jobName == "nightly-manual-abc12")
    #expect(model.validationMessage == nil)
    let long = WorkloadTriggerModel(cronJobName: String(repeating: "a", count: 70), suffix: "abc12") { _ in }
    #expect(long.jobName.count == 63)
    #expect(WorkloadTriggerModel.randomSuffix().count == 5)
  }

  @Test func validatesTheJobName() {
    let model = WorkloadTriggerModel(cronJobName: "nightly", suffix: "abc12") { _ in }
    model.jobName = ""
    #expect(model.validationMessage == "This field is required")
    model.jobName = "Bad_Name"
    #expect(model.validationMessage == WorkloadTriggerModel.invalidNameMessage)
    model.jobName = String(repeating: "a", count: 64)
    #expect(model.validationMessage == "Maximum length is 63")
    model.jobName = "a.b-c"
    #expect(model.validationMessage == nil)
    for name in ["-a", "a-", "a..b", "a.", ".a"] {
      #expect(!WorkloadTriggerModel.isSystemName(name), "\(name)")
    }
  }

  @Test func doesNotRunWithAnInvalidName() async {
    var ran: [String] = []
    let model = WorkloadTriggerModel(cronJobName: "nightly", suffix: "abc12") { ran.append($0) }
    model.jobName = "Bad Name"
    #expect(!(await model.trigger()))
    #expect(ran.isEmpty)
    model.jobName = "good-name"
    #expect(await model.trigger())
    #expect(ran == ["good-name"])
  }

  @Test func keepsTheDialogOpenWhenTheJobCannotBeCreated() async {
    let model = WorkloadTriggerModel(cronJobName: "nightly", suffix: "abc12") { _ in throw KubeError.http(409) }
    #expect(!(await model.trigger()))
    #expect(model.error == "HTTP 409")
  }

  @Test func createsAJobFromTheTemplateOwnedByTheCronJob() async throws {
    let transport = workloadCluster()
    let session = ResourceKitFixtures.session(transport: transport)
    try await WorkloadActions.trigger(F.cronJob("nightly"), jobName: "nightly-manual-abc12", client: session.client)
    let post = try #require(transport.writes.first)
    #expect(post.method == "POST")
    #expect(post.path.hasSuffix("/apis/batch/v1/namespaces/default/jobs"))
    let data = try #require(post.body)
    let object = try JSONSerialization.jsonObject(with: data)
    let body = try #require(object as? [String: Any])
    #expect(body["kind"] as? String == "Job")
    let metadata = try #require(body["metadata"] as? [String: Any])
    #expect(metadata["name"] as? String == "nightly-manual-abc12")
    #expect(metadata["namespace"] as? String == "default")
    #expect((metadata["annotations"] as? [String: String]) == ["cronjob.kubernetes.io/instantiate": "manual"])
    let owner = try #require((metadata["ownerReferences"] as? [[String: Any]])?.first)
    #expect(owner["kind"] as? String == "CronJob")
    #expect(owner["name"] as? String == "nightly")
    #expect(owner["uid"] as? String == "uid-nightly")
    #expect(owner["apiVersion"] as? String == "batch/v1")
    #expect(owner["controller"] as? Bool == true)
    #expect(owner["blockOwnerDeletion"] as? Bool == true)
    let spec = try #require(body["spec"] as? [String: Any])
    #expect(spec["completions"] as? Int == 1)
    let template = try #require(spec["template"] as? [String: Any])
    let podSpec = try #require(template["spec"] as? [String: Any])
    // Fields without a model in the app stay in the job.
    #expect((podSpec["dnsConfig"] as? [String: Any])?["nameservers"] as? [String] == ["1.1.1.1"])
    #expect((podSpec["schedulingGates"] as? [[String: String]]) == [["name": "gate"]])
    #expect(podSpec["hostUsers"] as? Bool == false)
    let container = try #require((podSpec["containers"] as? [[String: Any]])?.first)
    #expect(container["volumeDevices"] != nil)
  }

  @Test func refusesACronJobWithoutATemplate() async throws {
    let transport = workloadCluster()
    let session = ResourceKitFixtures.session(transport: transport)
    let cron = F.decode(
      CronJob.self,
      #"{"apiVersion":"batch/v1","kind":"CronJob","metadata":{"name":"empty","namespace":"default"},"spec":{"schedule":"* * * * *"}}"#
    )
    await #expect(throws: WorkloadError.noJobTemplate("empty")) {
      try await WorkloadActions.trigger(cron, jobName: "x", client: session.client)
    }
    #expect(transport.writes.isEmpty)
    #expect(WorkloadError.noJobTemplate("empty").errorDescription == "CronJob empty has no jobTemplate")
  }
}
