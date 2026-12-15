/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import DesignSystem
import Foundation
import KubeKit
import Testing

@testable import AppFeatures

@Suite struct WorkloadPodsTests {
  typealias F = WorkloadFixtures

  @Test func findsThePodsAWorkloadOwns() {
    let pods = [F.pod("a", owner: "rs-1"), F.pod("b", owner: "rs-2"), F.pod("c")]
    #expect(WorkloadLogic.pods(ownedBy: "rs-1", in: pods).map(\.name) == ["a"])
    #expect(WorkloadLogic.pods(ownedBy: "none", in: pods).isEmpty)
  }

  @Test func findsThePodsOfADeploymentByTheLabelsOfItsTemplateInItsNamespace() {
    let deployment = F.deployment("web", namespace: "default")
    let pods = [
      F.pod("match", labels: ["app": "web", "extra": "1"]), F.pod("other", labels: ["app": "db"]),
      F.pod("elsewhere", namespace: "kube-system", labels: ["app": "web"]), F.pod("bare", labels: [:]),
    ]
    #expect(WorkloadLogic.pods(of: deployment, in: pods).map(\.name) == ["match"])
  }

  @Test func countsTheStatusesInTheOrderTheyFirstShow() {
    let pods = [F.pod("a"), F.pod("b", phase: "Pending"), F.pod("c"), F.pod("d", phase: "Failed")]
    let counts = WorkloadLogic.statusCounts(of: pods)
    #expect(counts.map(\.status) == ["Running", "Pending", "Failed"])
    #expect(counts.map(\.count) == [2, 1, 1])
  }

  @Test func rollsThePodsUpByTheWorstStatus() {
    #expect(WorkloadLogic.rollup(of: []) == .running)
    #expect(WorkloadLogic.rollup(of: [F.pod("a"), F.pod("b", phase: "Pending")]) == .pending)
    #expect(WorkloadLogic.rollup(of: [F.pod("a", phase: "Pending"), F.pod("b", phase: "Failed")]) == .failed)
  }
}

@Suite struct WorkloadJobsLogicTests {
  typealias F = WorkloadFixtures

  @Test func readsTheStatusOfAJobFromItsConditions() {
    #expect(WorkloadLogic.statusText(of: F.job()) == "Unknown")
    let complete = F.job(conditions: #"{"type":"Complete","status":"True"}"#)
    #expect(WorkloadLogic.statusText(of: complete) == "Complete")
    #expect(WorkloadLogic.statusTone(of: complete) == .success)
    let failed = F.job(conditions: #"{"type":"Failed","status":"True"}"#)
    #expect(WorkloadLogic.statusText(of: failed) == "Failed")
    #expect(WorkloadLogic.statusTone(of: failed) == .error)
    let target = F.job(conditions: #"{"type":"FailureTarget","status":"True"}"#)
    #expect(WorkloadLogic.statusText(of: target) == "FailureTarget")
    #expect(WorkloadLogic.statusTone(of: target) == .error)
    let suspended = F.job(conditions: #"{"type":"Suspended","status":"True"}"#)
    #expect(WorkloadLogic.statusText(of: suspended) == "Suspended")
    #expect(WorkloadLogic.statusTone(of: suspended) == .warning)
    let running = F.job(conditions: #"{"type":"Other","status":"True"}"#)
    #expect(WorkloadLogic.statusText(of: running) == "Running")
    #expect(WorkloadLogic.statusTone(of: running) == .info)
  }

  @Test func readsAJobThatIsBeingDeleted() {
    let other = #"{"type":"Other","status":"True"}"#
    #expect(WorkloadLogic.statusText(of: F.job(conditions: other, deleting: true)) == "Terminating")
    #expect(WorkloadLogic.statusText(of: F.job(conditions: other, deleting: true, finalizers: true)) == "Finalizing")
    #expect(WorkloadLogic.statusTone(of: F.job(conditions: other, deleting: true)) == nil)
    // A finished job keeps its result while it is deleted.
    let done = #"{"type":"Complete","status":"True"}"#
    #expect(WorkloadLogic.statusText(of: F.job(conditions: done, deleting: true)) == "Complete")
  }

  @Test func formatsTheDurationOfAJob() {
    #expect(WorkloadLogic.durationText(of: F.job()) == "5m")
    let running = F.job(status: #""startTime":"2026-01-01T10:00:00Z""#)
    let now = Date(timeIntervalSince1970: 1_767_261_600 + 90)
    #expect(WorkloadLogic.durationText(of: running, now: now) == "90s")
    #expect(WorkloadLogic.durationText(of: F.job(status: "")) == "0s")
  }

  @Test @MainActor func tellsTheStartAndTheCompletionInTheTooltipOfTheDuration() {
    #expect(JobsResources.durationTooltip(F.job(status: "")) == "")
    #expect(
      JobsResources.durationTooltip(F.job(status: #""startTime":"2026-01-01T10:00:00Z""#))
        == "Start time: 2026-01-01T10:00:00Z")
    let tooltip = JobsResources.durationTooltip(F.job())
    #expect(tooltip.hasPrefix("Start time: "))
    #expect(tooltip.contains("\nCompletion time: "))
  }

  @Test func tellsThePodStatusesOfAJob() {
    #expect(WorkloadLogic.podStatusesText(of: F.job(status: "")) == "0 Active / 0 Succeeded / 0 Failed")
    #expect(
      WorkloadLogic.podStatusesText(of: F.job(status: #""active":2,"succeeded":3,"failed":1"#))
        == "2 Active / 3 Succeeded / 1 Failed")
    #expect(
      WorkloadLogic.podStatusesText(of: F.job(status: #""active":2,"ready":1,"succeeded":3,"failed":1"#))
        == "2 Active (1 Ready) / 3 Succeeded / 1 Failed")
  }

  @Test func findsTheJobsOfACronJobByKindAndName() {
    let cron = F.cronJob("nightly")
    let jobs = [
      F.job("a", owner: "nightly"), F.job("b", owner: "other"), F.job("c"),
      F.job("d", owner: "nightly", conditions: #"{"type":"Complete","status":"True"}"#),
    ]
    #expect(WorkloadLogic.jobs(of: cron, in: jobs).map(\.name) == ["a", "d"])
    #expect(WorkloadLogic.activeJobs(of: cron, in: jobs) == 1)
    #expect(WorkloadLogic.activeJobs(of: cron, in: []) == 0)
  }

  @Test func ordersTheJobsOfACronJobLatestStartFirst() {
    let jobs = [
      F.job("old", owner: "nightly", status: #""startTime":"2026-01-01T10:00:00Z""#),
      F.job("new", owner: "nightly", status: #""startTime":"2026-01-03T10:00:00Z""#),
      F.job("none", owner: "nightly", status: ""),
    ]
    #expect(WorkloadLogic.jobsByStart(of: F.cronJob("nightly"), in: jobs).map(\.name) == ["new", "old", "none"])
  }
}

@Suite struct WorkloadCronJobLogicTests {
  typealias F = WorkloadFixtures

  @Test func showsNeverForAScheduleThatCannotRun() {
    #expect(WorkloadLogic.scheduleText(of: F.cronJob(schedule: "0 0 * * *")) == "0 0 * * *")
    #expect(WorkloadLogic.scheduleText(of: F.cronJob(schedule: "0 0 31 2 *")) == "never")
    #expect(WorkloadLogic.scheduleDescription(of: F.cronJob(schedule: "0   0 31 2 *")) == "0 0 31 2 * (never ran)")
    #expect(WorkloadLogic.scheduleDescription(of: F.cronJob(schedule: "*/5  * * * *")) == "*/5 * * * *")
  }

  @Test func tellsHowLongAgoTheCronJobRan() {
    let now = Date(timeIntervalSince1970: 1_767_261_600 + 3 * 3600)
    #expect(WorkloadLogic.lastScheduleText(of: F.cronJob(), now: now) == "-")
    #expect(WorkloadLogic.lastScheduleSortKey(of: F.cronJob(), now: now) == 0)
    let ran = F.cronJob(lastSchedule: "2026-01-01T10:00:00Z")
    #expect(WorkloadLogic.lastScheduleText(of: ran, now: now) == "3h")
    #expect(WorkloadLogic.lastScheduleSortKey(of: ran, now: now) == 3 * 3600 * 1000)
  }
}

@Suite struct WorkloadDeploymentLogicTests {
  typealias F = WorkloadFixtures

  @Test func summarizesTheReplicas() {
    let deployment = F.deployment()
    #expect(WorkloadLogic.replicasText(of: deployment) == "2/3")
    #expect(WorkloadLogic.replicasSortKey(of: deployment) == 2_000_003)
    #expect(
      WorkloadLogic.replicasSummary(of: deployment)
        == "3 desired, 3 updated, 3 total, 2 available, 1 unavailable")
    let empty = F.deployment(replicas: 0, status: "{}")
    #expect(WorkloadLogic.replicasText(of: empty) == "0/0")
    #expect(WorkloadLogic.replicasSummary(of: empty) == "0 desired, 0 updated, 0 total, 0 available, 0 unavailable")
  }

  @Test func listsTheConditionsThatAreTrueAndReady() {
    let conditions = [
      KubeCondition(type: "Available", status: "True", lastTransitionTime: "2026-01-01T10:00:00Z"),
      KubeCondition(type: "Progressing", status: "False", lastTransitionTime: "2026-01-01T11:00:00Z"),
      KubeCondition(type: "Ready", status: "False", lastTransitionTime: "2026-01-01T09:00:00Z"),
      KubeCondition(type: "Synced", status: "Unknown"),
    ]
    #expect(WorkloadLogic.listedConditions(conditions).map(\.name) == ["NotReady", "Available"])
    #expect(WorkloadLogic.listedConditions([]).isEmpty)
    let ready = [KubeCondition(type: "Available", status: "True"), KubeCondition(type: "Ready", status: "True")]
    #expect(WorkloadLogic.listedConditions(ready).map(\.name) == ["Ready", "Available"])
  }

  @Test func sortsTheConditionsLatestFirstThenByTypePriority() {
    let conditions = [
      KubeCondition(type: "Initialized", status: "True", lastTransitionTime: "2026-01-01T10:00:00Z"),
      KubeCondition(type: "Ready", status: "True", lastTransitionTime: "2026-01-01T10:00:00Z"),
      KubeCondition(type: "Late", status: "True", lastTransitionTime: "2026-01-02T10:00:00Z"),
      KubeCondition(type: "PodScheduled", status: "True", lastTransitionTime: "2026-01-01T10:00:00Z"),
    ]
    #expect(WorkloadLogic.sortedConditions(conditions).map(\.type) == ["Late", "Ready", "Initialized", "PodScheduled"])
  }

  @Test func marksFalseAndUnknownConditionsAsFailing() {
    #expect(WorkloadLogic.isFailing(KubeCondition(type: "A", status: "False")))
    #expect(WorkloadLogic.isFailing(KubeCondition(type: "A", status: "Unknown")))
    #expect(!WorkloadLogic.isFailing(KubeCondition(type: "A", status: "True")))
  }

  @Test @MainActor func writesTheLinesOfAConditionTooltipByTheNamesOfItsFields() {
    let condition = KubeCondition(type: "Available", status: "True", reason: "Up", message: "all good")
    #expect(
      WorkloadLogic.conditionLines(condition) == ["Message: all good", "Reason: Up", "Status: True", "Type: Available"])
  }

  @Test func keepsTheSliderWithinItsLimits() {
    #expect(WorkloadLogic.scaleMax(current: 0) == 100)
    #expect(WorkloadLogic.scaleMax(current: 50) == 100)
    #expect(WorkloadLogic.scaleMax(current: 51) == 102)
    #expect(WorkloadLogic.scaleMax(current: 300) == 600)
    #expect(WorkloadLogic.scaleWarning(current: 9, desired: 91))
    #expect(!WorkloadLogic.scaleWarning(current: 9, desired: 90))
    #expect(!WorkloadLogic.scaleWarning(current: 10, desired: 100))
  }

  @Test func writesTheRestartAndSuspendPatches() throws {
    let patch = WorkloadLogic.restartPatch(now: Date(timeIntervalSince1970: 1_767_261_600.5))
    let body = try #require(try JSONSerialization.jsonObject(with: patch) as? [String: Any])
    let annotations =
      (((body["spec"] as? [String: Any])?["template"] as? [String: Any])?["metadata"] as? [String: Any])?[
        "annotations"] as? [String: String]
    #expect(annotations == ["kubectl.kubernetes.io/restartedAt": "2026-01-01T10:00:00.500Z"])
    #expect(String(decoding: WorkloadLogic.suspendPatch(true), as: UTF8.self) == #"{"spec":{"suspend":true}}"#)
    #expect(String(decoding: WorkloadLogic.suspendPatch(false), as: UTF8.self) == #"{"spec":{"suspend":false}}"#)
  }
}
