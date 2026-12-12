/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation
import SidecarClient

public struct CrossVersionObjectReference: Codable, Sendable, Equatable {
  public var kind: String
  public var name: String
  public var apiVersion: String?
}

/// One metric of an autoscaler, in the shape of `autoscaling/v2` or of `v2beta1`: the `type`,
/// and the member the type names (`resource`, `external`, `object`, `pods`, `containerResource`),
/// kept as sent because the two versions differ in their fields.
public struct HPAMetric: Codable, Sendable, Equatable {
  public var type: String
  public var resource: JSONValue?
  public var external: JSONValue?
  public var object: JSONValue?
  public var pods: JSONValue?
  public var containerResource: JSONValue?
}

public struct HorizontalPodAutoscalerSpec: Codable, Sendable, Equatable {
  public var scaleTargetRef: CrossVersionObjectReference?
  public var minReplicas: Int?
  public var maxReplicas: Int?
  public var metrics: [HPAMetric]?
  public var behavior: JSONValue?
  /// Only in `autoscaling/v1`.
  public var targetCPUUtilizationPercentage: Int?
}

public struct HorizontalPodAutoscalerStatus: Codable, Sendable, Equatable {
  public var conditions: [KubeCondition]?
  public var currentReplicas: Int?
  public var desiredReplicas: Int?
  public var currentMetrics: [HPAMetric]?
  /// Only in `autoscaling/v1`.
  public var currentCPUUtilizationPercentage: Int?
}

/// `HorizontalPodAutoscaler` of `packages/kube-object`.
public struct HorizontalPodAutoscaler: KubeModel {
  public static let resource = KubeResource(
    group: "autoscaling", version: "v2", plural: "horizontalpodautoscalers", kind: "HorizontalPodAutoscaler",
    isNamespaced: true)
  public static let versionOptions = KubeVersionOptions(
    checkPreferredVersion: true, allowedUsableVersions: ["autoscaling": ["v2", "v2beta2", "v2beta1", "v1"]])

  public var kind: String?
  public var apiVersion: String?
  public var metadata: KubeMetadata
  public var spec: HorizontalPodAutoscalerSpec?
  public var status: HorizontalPodAutoscalerStatus?

  public var maxPods: Int { spec?.maxReplicas ?? 0 }
  public var minPods: Int { spec?.minReplicas ?? 0 }
  public var replicas: Int { status?.currentReplicas ?? 0 }
  public var conditions: [KubeCondition] { status?.conditions ?? [] }
  public var readyConditions: [KubeCondition] { conditions.filter(\.isReady) }
  public var metrics: [HPAMetric] { spec?.metrics ?? [] }
  public var currentMetrics: [HPAMetric] { status?.currentMetrics ?? [] }
}

public struct RecommendedContainerResources: Codable, Sendable, Equatable {
  public var containerName: String?
  public var target: [String: String]?
  public var lowerBound: [String: String]?
  public var upperBound: [String: String]?
  public var uncappedTarget: [String: String]?
}

public struct ContainerResourcePolicy: Codable, Sendable, Equatable {
  public var containerName: String?
  public var mode: String?
  public var minAllowed: [String: String]?
  public var maxAllowed: [String: String]?
  public var controlledResources: [String]?
  public var controlledValues: String?
}

public struct VerticalPodAutoscalerSpec: Codable, Sendable, Equatable {
  public struct UpdatePolicy: Codable, Sendable, Equatable {
    public var minReplicas: Int?
    /// `Off`, `Initial`, `Recreate` or `Auto`.
    public var updateMode: String?
  }

  public struct ResourcePolicy: Codable, Sendable, Equatable {
    public var containerPolicies: [ContainerResourcePolicy]?
  }

  public var targetRef: CrossVersionObjectReference?
  public var updatePolicy: UpdatePolicy?
  public var resourcePolicy: ResourcePolicy?
  public var recommenders: [[String: String]]?
}

public struct VerticalPodAutoscalerStatus: Codable, Sendable, Equatable {
  public struct Recommendation: Codable, Sendable, Equatable {
    public var containerRecommendations: [RecommendedContainerResources]?
  }

  public var conditions: [KubeCondition]?
  public var recommendation: Recommendation?
}

/// `VerticalPodAutoscaler` of `packages/kube-object`.
public struct VerticalPodAutoscaler: KubeModel {
  public static let resource = KubeResource(
    group: "autoscaling.k8s.io", version: "v1", plural: "verticalpodautoscalers", kind: "VerticalPodAutoscaler",
    isNamespaced: true)

  public var kind: String?
  public var apiVersion: String?
  public var metadata: KubeMetadata
  public var spec: VerticalPodAutoscalerSpec?
  public var status: VerticalPodAutoscalerStatus?

  public var conditions: [KubeCondition] { status?.conditions ?? [] }
  public var readyConditions: [KubeCondition] { conditions.filter(\.isReady) }
  /// `getMode()`: `Auto` unless the update policy names another.
  public var mode: String { spec?.updatePolicy?.updateMode ?? "Auto" }
}

public struct PodDisruptionBudgetSpec: Codable, Sendable, Equatable {
  public var minAvailable: IntOrString?
  public var maxUnavailable: IntOrString?
  public var selector: LabelSelector?
}

public struct PodDisruptionBudgetStatus: Codable, Sendable, Equatable {
  public var conditions: [KubeCondition]?
  public var currentHealthy: Int?
  public var desiredHealthy: Int?
  public var disruptedPods: [String: String]?
  public var disruptionsAllowed: Int?
  public var expectedPods: Int?
  public var observedGeneration: Int?
}

/// `PodDisruptionBudget` of `packages/kube-object`. The TypeScript names `policy/v1beta1`,
/// which the API server no longer serves; `policy/v1` has the same fields.
public struct PodDisruptionBudget: KubeModel {
  public static let resource = KubeResource(
    group: "policy", version: "v1", plural: "poddisruptionbudgets", kind: "PodDisruptionBudget", isNamespaced: true)
  public static let versionOptions = KubeVersionOptions(
    checkPreferredVersion: true, allowedUsableVersions: ["policy": ["v1", "v1beta1"]])

  public var kind: String?
  public var apiVersion: String?
  public var metadata: KubeMetadata
  public var spec: PodDisruptionBudgetSpec?
  public var status: PodDisruptionBudgetStatus?

  public var selectors: [String] { KubeLabels.stringify(spec?.selector?.matchLabels) }
  public var minAvailable: String { spec?.minAvailable?.description ?? "N/A" }
  public var maxUnavailable: String { spec?.maxUnavailable?.description ?? "N/A" }
  public var currentHealthy: Int { status?.currentHealthy ?? 0 }
  public var desiredHealthy: Int { status?.desiredHealthy ?? 0 }
}
