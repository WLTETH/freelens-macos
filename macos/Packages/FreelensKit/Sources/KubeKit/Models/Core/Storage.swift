/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation

public struct PersistentVolumeSpec: Codable, Sendable, Equatable {
  public var accessModes: [String]?
  public var capacity: [String: String]?
  public var storageClassName: String?
  public var volumeMode: String?
  public var mountOptions: [String]?
  public var claimRef: ObjectReference?
  public var persistentVolumeReclaimPolicy: String?
  public var nfs: NFSVolume?
  public var flexVolume: FlexVolume?

  public struct NFSVolume: Codable, Sendable, Equatable {
    public var path: String
    public var server: String
  }

  public struct FlexVolume: Codable, Sendable, Equatable {
    public var driver: String
    public var options: [String: String]?
  }
}

public struct PersistentVolumeStatus: Codable, Sendable, Equatable {
  public var phase: String?
  public var reason: String?
}

/// `PersistentVolume` of `packages/kube-object`.
public struct PersistentVolume: KubeModel {
  public static let resource = KubeResource(
    group: "", version: "v1", plural: "persistentvolumes", kind: "PersistentVolume", isNamespaced: false)

  public var kind: String?
  public var apiVersion: String?
  public var metadata: KubeMetadata
  public var spec: PersistentVolumeSpec?
  public var status: PersistentVolumeStatus?

  /// `getCapacity()`: the `storage` quantity as sent.
  public var capacity: String? { spec?.capacity?["storage"].flatMap { $0.isEmpty ? nil : $0 } }
  /// `getCapacity(true)`: in bytes, 0 without a capacity.
  public var capacityBytes: Double { capacity.flatMap(KubeQuantity.bytes) ?? 0 }
  public var phase: String { status?.phase.flatMap { $0.isEmpty ? nil : $0 } ?? "-" }
  public var storageClassName: String { spec?.storageClassName ?? "" }
  public var claimRefName: String { spec?.claimRef?.name ?? "" }
}

public struct PersistentVolumeClaimSpec: Codable, Sendable, Equatable {
  public var accessModes: [String]?
  public var dataSource: TypedLocalObjectReference?
  public var dataSourceRef: TypedLocalObjectReference?
  public var resources: ResourceRequirements?
  public var selector: LabelSelector?
  public var storageClassName: String?
  public var volumeMode: String?
  public var volumeName: String?
}

public struct PersistentVolumeClaimStatus: Codable, Sendable, Equatable {
  public var phase: String?
}

/// `PersistentVolumeClaim` of `packages/kube-object`.
public struct PersistentVolumeClaim: KubeModel {
  public static let resource = KubeResource(
    group: "", version: "v1", plural: "persistentvolumeclaims", kind: "PersistentVolumeClaim", isNamespaced: true)

  public var kind: String?
  public var apiVersion: String?
  public var metadata: KubeMetadata
  public var spec: PersistentVolumeClaimSpec?
  public var status: PersistentVolumeClaimStatus?

  /// `getPods()`: the pods of the same namespace that mount the claim.
  public func pods(in pods: [Pod]) -> [Pod] {
    pods.filter { $0.namespace == namespace && $0.volumes.contains { $0.claimName == name } }
  }

  /// `getStorage()`.
  public var storage: String { spec?.resources?.requests?["storage"] ?? "-" }
  public var matchLabels: [String] { spec?.selector?.matchLabelStrings ?? [] }
  public var matchExpressions: [LabelMatchExpression] { spec?.selector?.matchExpressions ?? [] }
  public var phase: String { status?.phase ?? "-" }
}
