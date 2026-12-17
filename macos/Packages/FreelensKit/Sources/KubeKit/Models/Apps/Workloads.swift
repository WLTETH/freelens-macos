/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation

public struct DeploymentStrategy: Codable, Sendable, Equatable {
  public struct RollingUpdate: Codable, Sendable, Equatable {
    public var maxUnavailable: IntOrString?
    public var maxSurge: IntOrString?
  }

  public var type: String?
  public var rollingUpdate: RollingUpdate?
}

public struct DeploymentSpec: Codable, Sendable, Equatable {
  public var replicas: Int?
  public var selector: LabelSelector?
  public var template: PodTemplateSpec?
  public var strategy: DeploymentStrategy?
  public var minReadySeconds: Int?
  public var revisionHistoryLimit: Int?
  public var paused: Bool?
}

public struct DeploymentStatus: Codable, Sendable, Equatable {
  public var observedGeneration: Int?
  public var replicas: Int?
  public var updatedReplicas: Int?
  public var readyReplicas: Int?
  public var availableReplicas: Int?
  public var unavailableReplicas: Int?
  public var conditions: [KubeCondition]?
}

/// `Deployment` of `packages/kube-object`.
public struct Deployment: KubeModel {
  public static let resource = KubeResource(
    group: "apps", version: "v1", plural: "deployments", kind: "Deployment", isNamespaced: true)

  public var kind: String?
  public var apiVersion: String?
  public var metadata: KubeMetadata
  public var spec: DeploymentSpec?
  public var status: DeploymentStatus?

  public var selectors: [String] { KubeLabels.stringify(spec?.selector?.matchLabels) }
  public var nodeSelectors: [String] { spec?.template?.nodeSelectors ?? [] }
  public var templateLabels: [String] { spec?.template?.labelStrings ?? [] }
  public var tolerations: [Toleration] { spec?.template?.tolerations ?? [] }
  public var affinityNumber: Int { spec?.template?.affinityNumber ?? 0 }

  /// `getConditions()`.
  public func conditions(activeOnly: Bool = false) -> [KubeCondition] {
    let conditions = status?.conditions ?? []
    return activeOnly ? conditions.filter { $0.status == "True" } : conditions
  }

  /// `getConditionsText()`: the types of the active conditions, separated by a space.
  public func conditionsText(activeOnly: Bool = true) -> String {
    conditions(activeOnly: activeOnly).map(\.type).joined(separator: " ")
  }

  public var replicas: Int { spec?.replicas ?? 0 }
}

public struct DaemonSetSpec: Codable, Sendable, Equatable {
  public struct UpdateStrategy: Codable, Sendable, Equatable {
    public struct RollingUpdate: Codable, Sendable, Equatable {
      public var maxUnavailable: IntOrString?
      public var maxSurge: IntOrString?
    }

    public var type: String?
    public var rollingUpdate: RollingUpdate?
  }

  public var selector: LabelSelector?
  public var template: PodTemplateSpec?
  public var updateStrategy: UpdateStrategy?
  public var minReadySeconds: Int?
  public var revisionHistoryLimit: Int?
}

public struct DaemonSetStatus: Codable, Sendable, Equatable {
  public var collisionCount: Int?
  public var currentNumberScheduled: Int?
  public var desiredNumberScheduled: Int?
  public var numberAvailable: Int?
  public var numberMisscheduled: Int?
  public var numberReady: Int?
  public var numberUnavailable: Int?
  public var observedGeneration: Int?
  public var updatedNumberScheduled: Int?
  public var conditions: [KubeCondition]?
}

/// `DaemonSet` of `packages/kube-object`.
public struct DaemonSet: KubeModel {
  public static let resource = KubeResource(
    group: "apps", version: "v1", plural: "daemonsets", kind: "DaemonSet", isNamespaced: true)

  public var kind: String?
  public var apiVersion: String?
  public var metadata: KubeMetadata
  public var spec: DaemonSetSpec?
  public var status: DaemonSetStatus?

  public var selectors: [String] { KubeLabels.stringify(spec?.selector?.matchLabels) }
  public var nodeSelectors: [String] { spec?.template?.nodeSelectors ?? [] }
  public var templateLabels: [String] { spec?.template?.labelStrings ?? [] }
  public var tolerations: [Toleration] { spec?.template?.tolerations ?? [] }
  public var affinityNumber: Int { spec?.template?.affinityNumber ?? 0 }
  /// `getImages()`: of the containers and the init containers.
  public var images: [String] { spec?.template?.images(includeInit: true) ?? [] }
}

public struct ReplicaSetSpec: Codable, Sendable, Equatable {
  public var replicas: Int?
  public var selector: LabelSelector?
  public var template: PodTemplateSpec?
  public var minReadySeconds: Int?
}

public struct ReplicaSetStatus: Codable, Sendable, Equatable {
  public var replicas: Int?
  public var fullyLabeledReplicas: Int?
  public var readyReplicas: Int?
  public var availableReplicas: Int?
  public var observedGeneration: Int?
  public var conditions: [KubeCondition]?
}

/// `ReplicaSet` of `packages/kube-object`.
public struct ReplicaSet: KubeModel {
  public static let resource = KubeResource(
    group: "apps", version: "v1", plural: "replicasets", kind: "ReplicaSet", isNamespaced: true)

  public var kind: String?
  public var apiVersion: String?
  public var metadata: KubeMetadata
  public var spec: ReplicaSetSpec?
  public var status: ReplicaSetStatus?

  public var selectors: [String] { KubeLabels.stringify(spec?.selector?.matchLabels) }
  public var nodeSelectors: [String] { spec?.template?.nodeSelectors ?? [] }
  public var templateLabels: [String] { spec?.template?.labelStrings ?? [] }
  public var tolerations: [Toleration] { spec?.template?.tolerations ?? [] }
  public var affinityNumber: Int { spec?.template?.affinityNumber ?? 0 }
  public var desired: Int { spec?.replicas ?? 0 }
  /// `getCurrent()`: the available replicas.
  public var current: Int { status?.availableReplicas ?? 0 }
  public var ready: Int { status?.readyReplicas ?? 0 }
  /// `getImages()`: of the containers only.
  public var images: [String] { spec?.template?.images() ?? [] }
}

public struct StatefulSetSpec: Codable, Sendable, Equatable {
  public var serviceName: String?
  public var replicas: Int?
  public var selector: LabelSelector?
  public var template: PodTemplateSpec?
  public var volumeClaimTemplates: [PersistentVolumeClaimTemplate]?
  public var podManagementPolicy: String?
  public var minReadySeconds: Int?
  public var revisionHistoryLimit: Int?
}

public struct PersistentVolumeClaimTemplate: Codable, Sendable, Equatable {
  public var metadata: KubeMetadata?
  public var spec: PersistentVolumeClaimSpec?
}

public struct StatefulSetStatus: Codable, Sendable, Equatable {
  public var observedGeneration: Int?
  public var replicas: Int?
  public var currentReplicas: Int?
  public var readyReplicas: Int?
  public var currentRevision: String?
  public var updateRevision: String?
  public var collisionCount: Int?
}

/// `StatefulSet` of `packages/kube-object`.
public struct StatefulSet: KubeModel {
  public static let resource = KubeResource(
    group: "apps", version: "v1", plural: "statefulsets", kind: "StatefulSet", isNamespaced: true)

  public var kind: String?
  public var apiVersion: String?
  public var metadata: KubeMetadata
  public var spec: StatefulSetSpec?
  public var status: StatefulSetStatus?

  public var selectors: [String] { KubeLabels.stringify(spec?.selector?.matchLabels) }
  public var nodeSelectors: [String] { spec?.template?.nodeSelectors ?? [] }
  public var templateLabels: [String] { spec?.template?.labelStrings ?? [] }
  public var tolerations: [Toleration] { spec?.template?.tolerations ?? [] }
  public var affinityNumber: Int { spec?.template?.affinityNumber ?? 0 }
  public var replicas: Int { spec?.replicas ?? 0 }
  public var images: [String] { spec?.template?.images() ?? [] }
}
