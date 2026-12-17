/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation

@testable import KubeKit

extension ModelFixtures {
  static let workloadTypes: [any KubeModel.Type] = [
    Deployment.self, DaemonSet.self, ReplicaSet.self, StatefulSet.self, Job.self, CronJob.self,
    HorizontalPodAutoscaler.self, VerticalPodAutoscaler.self, PodDisruptionBudget.self,
  ]

  private static let template = #"{"metadata":{"labels":{"app":"web"}},"spec":{"containers":[{"name":"c","image":"nginx"}]}}"#

  static let workloadJSON: [String: String] = [
    "Deployment": object(
      "Deployment", "apps/v1",
      #","spec":{"replicas":2,"selector":{"matchLabels":{"app":"web"}},"template":\#(template),"strategy":{"type":"RollingUpdate","rollingUpdate":{"maxUnavailable":"25%","maxSurge":1}}},"status":{"replicas":2}"#),
    "DaemonSet": object(
      "DaemonSet", "apps/v1",
      #","spec":{"selector":{"matchLabels":{"app":"web"}},"template":\#(template),"updateStrategy":{"type":"RollingUpdate"}},"status":{"numberReady":1}"#),
    "ReplicaSet": object("ReplicaSet", "apps/v1", #","spec":{"replicas":1,"selector":{},"template":\#(template)}"#),
    "StatefulSet": object(
      "StatefulSet", "apps/v1", #","spec":{"serviceName":"s","replicas":1,"template":\#(template),"volumeClaimTemplates":[{"metadata":{"name":"data"},"spec":{"accessModes":["ReadWriteOnce"]}}]}"#),
    "Job": object("Job", "batch/v1", #","spec":{"completions":1,"template":\#(template)},"status":{"succeeded":1}"#),
    "CronJob": object("CronJob", "batch/v1", #","spec":{"schedule":"* * * * *","jobTemplate":{"spec":{"template":\#(template)}}}"#),
    "HorizontalPodAutoscaler": object(
      "HorizontalPodAutoscaler", "autoscaling/v2",
      #","spec":{"scaleTargetRef":{"kind":"Deployment","name":"web","apiVersion":"apps/v1"},"maxReplicas":5,"metrics":[{"type":"Resource","resource":{"name":"cpu","target":{"type":"Utilization","averageUtilization":80}}}]},"status":{"currentReplicas":2,"desiredReplicas":2}"#),
    "VerticalPodAutoscaler": object(
      "VerticalPodAutoscaler", "autoscaling.k8s.io/v1",
      #","spec":{"targetRef":{"kind":"Deployment","name":"web"},"updatePolicy":{"updateMode":"Off"}},"status":{"recommendation":{"containerRecommendations":[{"containerName":"c","target":{"cpu":"100m"}}]}}"#),
    "PodDisruptionBudget": object(
      "PodDisruptionBudget", "policy/v1", #","spec":{"minAvailable":1,"selector":{"matchLabels":{"app":"web"}}},"status":{"currentHealthy":2}"#),
  ]
}
