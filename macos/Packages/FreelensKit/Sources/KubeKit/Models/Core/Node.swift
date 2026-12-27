/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation

public struct NodeTaint: Codable, Sendable, Equatable {
  public var key: String
  public var value: String?
  public var effect: String
  public var timeAdded: String?

  /// `formatNodeTaint`: `key=value:effect`, or `key:effect` without a value.
  public var formatted: String {
    if let value, !value.isEmpty { return "\(key)=\(value):\(effect)" }
    return "\(key):\(effect)"
  }
}

public struct NodeSpec: Codable, Sendable, Equatable {
  public var podCIDR: String?
  public var podCIDRs: [String]?
  public var providerID: String?
  public var externalID: String?
  public var taints: [NodeTaint]?
  public var unschedulable: Bool?
}

public struct NodeAddress: Codable, Sendable, Equatable {
  /// `Hostname`, `ExternalIP` or `InternalIP`.
  public var type: String
  public var address: String
}

public struct NodeSystemInfo: Codable, Sendable, Equatable {
  public var architecture: String?
  public var bootID: String?
  public var containerRuntimeVersion: String?
  public var kernelVersion: String?
  public var kubeProxyVersion: String?
  public var kubeletVersion: String?
  public var machineID: String?
  public var operatingSystem: String?
  public var osImage: String?
  public var systemUUID: String?
}

public struct ContainerImage: Codable, Sendable, Equatable {
  public var names: [String]?
  public var sizeBytes: Int?
}

public struct AttachedVolume: Codable, Sendable, Equatable {
  public var name: String
  public var devicePath: String?
}

public struct NodeStatus: Codable, Sendable, Equatable {
  public var capacity: [String: String]?
  public var allocatable: [String: String]?
  public var conditions: [KubeCondition]?
  public var addresses: [NodeAddress]?
  public var nodeInfo: NodeSystemInfo?
  public var images: [ContainerImage]?
  public var phase: String?
  public var volumesInUse: [String]?
  public var volumesAttached: [AttachedVolume]?
}

/// `Node` of `packages/kube-object`.
public struct Node: KubeModel {
  public static let resource = KubeResource(group: "", version: "v1", plural: "nodes", kind: "Node", isNamespaced: false)

  public var kind: String?
  public var apiVersion: String?
  public var metadata: KubeMetadata
  public var spec: NodeSpec?
  public var status: NodeStatus?

  private static let masterRoles: Set<String> = ["master", "control-plane"]

  public var taints: [NodeTaint] { spec?.taints ?? [] }
  public var isUnschedulable: Bool { spec?.unschedulable ?? false }

  /// `getRoleLabelItems()`: the role of each `node-role.kubernetes.io/<role>` label, then
  /// `kubernetes.io/role` and `node.kubernetes.io/role`.
  public var roleLabelItems: [String] {
    let labels = metadata.labels ?? [:]
    var roles: [String] = []
    for key in JSKeyOrder.keys(labels) {
      // `^.*node-role.kubernetes.io/+(?<role>.+)$`
      guard let range = key.range(of: "node-role.kubernetes.io/") else { continue }
      var role = key[range.upperBound...]
      while role.hasPrefix("/") { role = role.dropFirst() }
      if !role.isEmpty { roles.append(String(role)) }
    }
    if let role = labels["kubernetes.io/role"] { roles.append(role) }
    if let role = labels["node.kubernetes.io/role"] { roles.append(role) }
    return roles
  }

  public var isMasterNode: Bool { roleLabelItems.contains { Self.masterRoles.contains($0) } }
  public var roleLabels: String { roleLabelItems.joined(separator: ", ") }

  /// `getNodeConditionText()`: the types of the conditions that are true, separated by a space.
  public var conditionText: String {
    (status?.conditions ?? []).filter { $0.status == "True" }.map(\.type).joined(separator: " ")
  }

  /// `getConditions()`: a `SchedulingDisabled` condition comes first on a cordoned node.
  public var conditions: [KubeCondition] {
    let conditions = status?.conditions ?? []
    return isUnschedulable ? [KubeCondition(type: "SchedulingDisabled", status: "True")] + conditions : conditions
  }

  public var activeConditions: [KubeCondition] { conditions.filter { $0.status == "True" } }

  /// `getWarningConditions()`: `Ready` when it is not true, a pressure condition when it is.
  public var warningConditions: [KubeCondition] {
    let problemWhenTrue: Set<String> = ["MemoryPressure", "DiskPressure", "PIDPressure", "NetworkUnavailable"]
    return conditions.filter {
      $0.type == "Ready" ? $0.status != "True" : problemWhenTrue.contains($0.type) && $0.status == "True"
    }
  }

  /// `getCpuCapacity()`: in cores, 0 without a capacity.
  public var cpuCapacity: Double { status?.capacity?["cpu"].flatMap(KubeQuantity.cpuCores) ?? 0 }
  /// `getMemoryCapacity()`: in bytes, 0 without a capacity.
  public var memoryCapacity: Double { status?.capacity?["memory"].flatMap(KubeQuantity.bytes) ?? 0 }

  public var kubeletVersion: String { status?.nodeInfo?.kubeletVersion ?? "<unknown>" }
  public var kernelVersion: String { status?.nodeInfo?.kernelVersion ?? "<unknown>" }

  /// `getOperatingSystem()`.
  public var operatingSystem: String {
    [
      metadata.labels?["kubernetes.io/os"], metadata.labels?["beta.kubernetes.io/os"],
      status?.nodeInfo?.operatingSystem,
    ].compactMap { $0 }.first { !$0.isEmpty } ?? "linux"
  }

  public var operatingSystemImage: String? { status?.nodeInfo?.osImage }
  public var internalIP: String? { status?.addresses?.first { $0.type == "InternalIP" }?.address }
  public var externalIP: String? { status?.addresses?.first { $0.type == "ExternalIP" }?.address }
}
