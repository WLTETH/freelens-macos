/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation

public struct ReplicationControllerSpec: Codable, Sendable, Equatable {
  public var minReadySeconds: Int?
  public var replicas: Int?
  public var selector: [String: String]?
  public var template: PodTemplateSpec?
}

public struct ReplicationControllerStatus: Codable, Sendable, Equatable {
  public var availableReplicas: Int?
  public var fullyLabeledReplicas: Int?
  public var observedGeneration: Int?
  public var readyReplicas: Int?
  public var replicas: Int?
  public var conditions: [KubeCondition]?
}

/// `ReplicationController` of `packages/kube-object`.
public struct ReplicationController: KubeModel {
  public static let resource = KubeResource(
    group: "", version: "v1", plural: "replicationcontrollers", kind: "ReplicationController", isNamespaced: true)

  public var kind: String?
  public var apiVersion: String?
  public var metadata: KubeMetadata
  public var spec: ReplicationControllerSpec?
  public var status: ReplicationControllerStatus?

  public var minReadySeconds: Int { spec?.minReadySeconds ?? 0 }
  public var observedGeneration: Int? { status?.observedGeneration }
  public var selectorLabels: [String] { KubeLabels.stringify(spec?.selector) }
  public var replicas: Int? { status?.replicas }
  public var desiredReplicas: Int { spec?.replicas ?? 0 }
  public var availableReplicas: Int? { status?.availableReplicas }
  public var labeledReplicas: Int? { status?.fullyLabeledReplicas }
  public var conditions: [KubeCondition] { status?.conditions ?? [] }
}
