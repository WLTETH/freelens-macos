/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation
import Testing

@testable import KubeKit

@Suite struct WorkloadModelTests {
  private let template =
    #"{"metadata":{"labels":{"b":"2","a":"1"}},"spec":{"containers":[{"name":"c","image":"nginx"}],"initContainers":[{"name":"i","image":"busybox"}],"nodeSelector":{"disk":"ssd"},"tolerations":[{"key":"k"}],"affinity":{"nodeAffinity":{},"podAntiAffinity":{}}}}"#

  @Test func deploymentReadsItsTemplateAndConditions() throws {
    let deployment = try decode(
      Deployment.self,
      #"""
      {"metadata":{"name":"d"},"spec":{"replicas":3,"selector":{"matchLabels":{"app":"web"}},"template":\#(template)},
      "status":{"conditions":[{"type":"Available","status":"True"},{"type":"Progressing","status":"False"}]}}
      """#)
    #expect(deployment.selectors == ["app=web"])
    #expect(deployment.nodeSelectors == ["disk=ssd"])
    #expect(deployment.templateLabels == ["a=1", "b=2"])
    #expect(deployment.tolerations.map(\.key) == ["k"])
    #expect(deployment.affinityNumber == 2)
    #expect(deployment.replicas == 3)
    #expect(deployment.conditions().count == 2)
    #expect(deployment.conditionsText() == "Available")
    #expect(deployment.conditionsText(activeOnly: false) == "Available Progressing")
    #expect(try decode(Deployment.self, #"{"metadata":{"name":"d"}}"#).replicas == 0)
    #expect(try decode(Deployment.self, #"{"metadata":{"name":"d"}}"#).affinityNumber == 0)
  }

  @Test func imagesIncludeInitContainersOnlyWhereTheTypeScriptDoes() throws {
    func spec(_ kind: String) -> String {
      #"{"metadata":{"name":"x"},"spec":{"selector":{},"template":\#(template)}}"#
    }
    #expect(try decode(DaemonSet.self, spec("")).images == ["nginx", "busybox"])
    #expect(try decode(ReplicaSet.self, spec("")).images == ["nginx"])
    #expect(try decode(StatefulSet.self, spec("")).images == ["nginx"])
    #expect(try decode(Job.self, spec("")).images == ["nginx"])
  }

  @Test func kindsDeclareTheVersionOptionsOfTheirTypeScriptApi() {
    #expect(Job.versionOptions == KubeVersionOptions(checkPreferredVersion: true))
    #expect(CronJob.versionOptions == KubeVersionOptions(checkPreferredVersion: true))
    #expect(
      HorizontalPodAutoscaler.versionOptions
        == KubeVersionOptions(
          checkPreferredVersion: true, allowedUsableVersions: ["autoscaling": ["v2", "v2beta2", "v2beta1", "v1"]]))
    #expect(
      PodDisruptionBudget.versionOptions
        == KubeVersionOptions(checkPreferredVersion: true, allowedUsableVersions: ["policy": ["v1", "v1beta1"]]))
    #expect(Deployment.versionOptions == .fixed)
  }

  @Test func replicaSetCounts() throws {
    let set = try decode(
      ReplicaSet.self, #"{"metadata":{"name":"r"},"spec":{"replicas":3},"status":{"availableReplicas":2,"readyReplicas":1}}"#)
    #expect(set.desired == 3 && set.current == 2 && set.ready == 1)
    let bare = try decode(ReplicaSet.self, #"{"metadata":{"name":"r"}}"#)
    #expect(bare.desired == 0 && bare.current == 0 && bare.ready == 0)
  }

  @Test func jobCompletionsConditionsAndDuration() throws {
    let job = try decode(
      Job.self,
      #"""
      {"metadata":{"name":"j"},"spec":{"completions":3,"parallelism":2,"suspend":true},
      "status":{"succeeded":1,"startTime":"2026-01-01T00:00:00Z","completionTime":"2026-01-01T00:01:30Z",
      "conditions":[{"type":"Suspended","status":"False"},{"type":"Complete","status":"True"}]}}
      """#)
    #expect(job.desiredCompletions == 3 && job.completions == 1 && job.parallelism == 2)
    #expect(job.suspendFlag == "true" && job.isSuspended == true)
    #expect(job.condition?.type == "Complete")
    #expect(job.hasCondition("Suspended") && !job.hasCondition("Failed"))
    #expect(job.duration() == 90)

    let running = try decode(Job.self, #"{"metadata":{"name":"j"},"status":{"startTime":"2026-01-01T00:00:00Z"}}"#)
    #expect(running.duration(now: Date(timeIntervalSince1970: 1_767_225_600 + 10)) == 10)
    #expect(try decode(Job.self, #"{"metadata":{"name":"j"}}"#).duration() == 0)
    #expect(try decode(Job.self, #"{"metadata":{"name":"j"}}"#).suspendFlag == "false")
  }

  @Test func cronJobReadsItsJobTemplate() throws {
    let cron = try decode(
      CronJob.self,
      #"""
      {"metadata":{"name":"c"},"spec":{"schedule":"*/5 * * * *","suspend":false,
      "jobTemplate":{"spec":{"completions":2,"parallelism":1,"suspend":true,"selector":{"matchLabels":{"a":"b"}},"template":\#(template)}}},
      "status":{"lastScheduleTime":"2026-01-01T00:00:00Z"}}
      """#)
    #expect(cron.schedule == "*/5 * * * *")
    #expect(cron.suspendFlag == "false" && cron.jobSuspendFlag == "true")
    #expect(cron.jobSelectors == ["a=b"] && cron.jobNodeSelectors == ["disk=ssd"])
    #expect(cron.jobTemplateLabels == ["a=1", "b=2"] && cron.jobAffinityNumber == 2)
    #expect(cron.jobDesiredCompletions == 2 && cron.jobParallelism == 1)
    #expect(cron.lastScheduleDate == Date(timeIntervalSince1970: 1_767_225_600))
    #expect(cron.lastSuccessfulDate == nil)
  }

  @Test func cronJobNeverRunsOnADayItsMonthLacks() throws {
    func neverRuns(_ schedule: String) throws -> Bool {
      try decode(CronJob.self, #"{"metadata":{"name":"c"},"spec":{"schedule":"\#(schedule)"}}"#).isNeverRun
    }
    #expect(try neverRuns("0 0 31 2 *"))
    #expect(try neverRuns("0 0 30 2 *"))
    #expect(try !neverRuns("0 0 29 2 *"))
    #expect(try !neverRuns("0 0 31 1 *"))
    #expect(try !neverRuns("0 0 31 * *"))
    #expect(try !neverRuns("@daily"))
    #expect(try !neverRuns("* *"))
    #expect(try !neverRuns("0 0 31 13 *"))
    #expect(try !decode(CronJob.self, #"{"metadata":{"name":"c"}}"#).isNeverRun)
  }

  @Test func autoscalersReadConditionsAndMode() throws {
    let hpa = try decode(
      HorizontalPodAutoscaler.self,
      #"""
      {"metadata":{"name":"h"},"spec":{"minReplicas":1,"maxReplicas":5,"metrics":[{"type":"Resource","resource":{"name":"cpu"}}]},
      "status":{"currentReplicas":2,"currentMetrics":[{"type":"Pods","pods":{"current":{"averageValue":"1"}}}],
      "conditions":[{"type":"AbleToScale","status":"True","reason":"Ready","lastTransitionTime":"t1"},
      {"type":"ScalingLimited","status":"False","message":"cap","reason":"r","lastTransitionTime":"t2"}]}}
      """#)
    #expect(hpa.minPods == 1 && hpa.maxPods == 5 && hpa.replicas == 2)
    #expect(hpa.metrics.first?.type == "Resource" && hpa.metrics.first?.resource?["name"]?.stringValue == "cpu")
    #expect(hpa.currentMetrics.first?.pods != nil)
    #expect(hpa.readyConditions.map(\.type) == ["AbleToScale"])
    #expect(hpa.conditions.map(\.tooltip) == ["Ready (t1)", "cap (t2)"])
    #expect(try decode(HorizontalPodAutoscaler.self, #"{"metadata":{"name":"h"}}"#).maxPods == 0)

    let vpa = try decode(
      VerticalPodAutoscaler.self,
      #"{"metadata":{"name":"v"},"spec":{"targetRef":{"kind":"Deployment","name":"w"},"updatePolicy":{"updateMode":"Off"},"resourcePolicy":{"containerPolicies":[{"containerName":"c","mode":"Off"}]}}}"#)
    #expect(vpa.mode == "Off" && vpa.spec?.resourcePolicy?.containerPolicies?.first?.mode == "Off")
    #expect(try decode(VerticalPodAutoscaler.self, #"{"metadata":{"name":"v"}}"#).mode == "Auto")
  }

  @Test func disruptionBudgetShowsNumbersAndPercentages() throws {
    let budget = try decode(
      PodDisruptionBudget.self,
      #"{"metadata":{"name":"p"},"spec":{"minAvailable":2,"maxUnavailable":"30%","selector":{"matchLabels":{"a":"1"}}},"status":{"currentHealthy":3}}"#)
    #expect(budget.minAvailable == "2" && budget.maxUnavailable == "30%")
    #expect(budget.selectors == ["a=1"] && budget.currentHealthy == 3 && budget.desiredHealthy == 0)
    let bare = try decode(PodDisruptionBudget.self, #"{"metadata":{"name":"p"}}"#)
    #expect(bare.minAvailable == "N/A" && bare.maxUnavailable == "N/A")
  }

  @Test func statefulSetKeepsItsClaimTemplates() throws {
    let set = try decode(
      StatefulSet.self,
      #"{"metadata":{"name":"s"},"spec":{"replicas":2,"volumeClaimTemplates":[{"metadata":{"name":"data"},"spec":{"storageClassName":"fast"}}]}}"#)
    #expect(set.replicas == 2)
    #expect(set.spec?.volumeClaimTemplates?.first?.metadata?.name == "data")
    #expect(set.spec?.volumeClaimTemplates?.first?.spec?.storageClassName == "fast")
  }
}
