/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation
import SidecarClient

/// `PriorityClass` of `packages/kube-object`.
public struct PriorityClass: KubeModel {
  public static let resource = KubeResource(
    group: "scheduling.k8s.io", version: "v1", plural: "priorityclasses", kind: "PriorityClass", isNamespaced: false)

  public var kind: String?
  public var apiVersion: String?
  public var metadata: KubeMetadata
  public var description: String?
  public var globalDefault: Bool?
  public var preemptionPolicy: String?
  public var value: Int?

  /// `getGlobalDefault()`: `true` or `false`.
  public var globalDefaultFlag: String { String(globalDefault ?? false) }
  /// `getPreemptionPolicy()`.
  public var effectivePreemptionPolicy: String { preemptionPolicy.flatMap { $0.isEmpty ? nil : $0 } ?? "PreemptLowerPriority" }
}

/// `RuntimeClass` of `packages/kube-object`.
public struct RuntimeClass: KubeModel {
  public struct Overhead: Codable, Sendable, Equatable { public var podFixed: [String: String]? }
  public struct Scheduling: Codable, Sendable, Equatable {
    public var nodeSelector: [String: String]?
    public var tolerations: [Toleration]?
  }

  public static let resource = KubeResource(
    group: "node.k8s.io", version: "v1", plural: "runtimeclasses", kind: "RuntimeClass", isNamespaced: false)

  public var kind: String?
  public var apiVersion: String?
  public var metadata: KubeMetadata
  public var handler: String?
  public var overhead: Overhead?
  public var scheduling: Scheduling?

  /// `getPodFixed()`: `resource: quantity`, separated by commas.
  public var podFixed: String {
    (overhead?.podFixed ?? [:]).sorted { $0.key < $1.key }.map { "\($0.key): \($0.value)" }.joined(separator: ", ")
  }

  /// `getNodeSelectors()`: `key: value`.
  public var nodeSelectors: [String] {
    (scheduling?.nodeSelector ?? [:]).sorted { $0.key < $1.key }.map { "\($0.key): \($0.value)" }
  }

  public var tolerations: [Toleration] { scheduling?.tolerations ?? [] }
}

public struct LeaseSpec: Codable, Sendable, Equatable {
  public var acquireTime: String?
  public var holderIdentity: String?
  public var leaseDurationSeconds: Int?
  public var leaseTransitions: Int?
  public var renewTime: String?
}

/// `Lease` of `packages/kube-object`.
public struct Lease: KubeModel {
  public static let resource = KubeResource(
    group: "coordination.k8s.io", version: "v1", plural: "leases", kind: "Lease", isNamespaced: true)

  public var kind: String?
  public var apiVersion: String?
  public var metadata: KubeMetadata
  public var spec: LeaseSpec?

  public var acquireTime: String { spec?.acquireTime ?? "" }
  public var holderIdentity: String { spec?.holderIdentity ?? "" }
  public var renewTime: String { spec?.renewTime ?? "" }
}

public struct PodSecurityPolicySpec: Codable, Sendable, Equatable {
  public struct Range: Codable, Sendable, Equatable {
    public var min: Int
    public var max: Int
  }

  public struct IDRule: Codable, Sendable, Equatable {
    public var rule: String?
    public var ranges: [Range]?
  }

  public var privileged: Bool?
  public var allowPrivilegeEscalation: Bool?
  public var allowedCapabilities: [String]?
  public var defaultAddCapabilities: [String]?
  public var requiredDropCapabilities: [String]?
  public var hostIPC: Bool?
  public var hostNetwork: Bool?
  public var hostPID: Bool?
  public var hostPorts: [Range]?
  public var readOnlyRootFilesystem: Bool?
  public var volumes: [String]?
  public var fsGroup: IDRule?
  public var runAsGroup: IDRule?
  public var runAsUser: IDRule?
  public var supplementalGroups: IDRule?
  public var seLinux: JSONValue?
  public var allowedHostPaths: JSONValue?
  public var allowedCSIDrivers: JSONValue?
  public var allowedFlexVolumes: JSONValue?
  public var allowedProcMountTypes: [String]?
  public var allowedUnsafeSysctls: [String]?
  public var forbiddenSysctls: [String]?
  public var defaultAllowPrivilegeEscalation: Bool?
  public var runtimeClass: JSONValue?
}

/// `PodSecurityPolicy` of `packages/kube-object`.
public struct PodSecurityPolicy: KubeModel {
  public static let resource = KubeResource(
    group: "policy", version: "v1beta1", plural: "podsecuritypolicies", kind: "PodSecurityPolicy", isNamespaced: false)

  public var kind: String?
  public var apiVersion: String?
  public var metadata: KubeMetadata
  public var spec: PodSecurityPolicySpec?

  public var isPrivileged: Bool { spec?.privileged ?? false }
  public var volumes: [String] { spec?.volumes ?? [] }

  /// `getRules()`: the rule of each id policy, empty when it has none.
  public var rules: (fsGroup: String, runAsGroup: String, runAsUser: String, supplementalGroups: String, seLinux: String) {
    (
      spec?.fsGroup.map { $0.rule ?? "" } ?? "", spec?.runAsGroup.map { $0.rule ?? "" } ?? "",
      spec?.runAsUser.map { $0.rule ?? "" } ?? "", spec?.supplementalGroups.map { $0.rule ?? "" } ?? "",
      spec?.seLinux?["rule"]?.stringValue ?? ""
    )
  }
}
