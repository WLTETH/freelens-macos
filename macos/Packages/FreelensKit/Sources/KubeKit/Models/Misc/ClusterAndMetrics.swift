/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation

/// `Cluster` of the `cluster.k8s.io/v1alpha1` API, as `packages/kube-object` reads it.
public struct ClusterAPIObject: KubeModel {
  public struct Status: Codable, Sendable, Equatable {
    public struct Endpoint: Codable, Sendable, Equatable {
      public var host: String
      public var port: String?
    }

    public var apiEndpoints: [Endpoint]?
    public var errorMessage: String?
    public var errorReason: String?
  }

  public static let resource = KubeResource(
    group: "cluster.k8s.io", version: "v1alpha1", plural: "clusters", kind: "Cluster", isNamespaced: true)

  public var kind: String?
  public var apiVersion: String?
  public var metadata: KubeMetadata
  public var status: Status?

  /// `getStatus()`: `Removing`, `Creating` without a status, `Error` with a message, else `Active`.
  public var phase: String {
    if metadata.deletionTimestamp != nil { return "Removing" }
    guard let status else { return "Creating" }
    if let message = status.errorMessage, !message.isEmpty { return "Error" }
    return "Active"
  }
}

public struct MetricsUsage: Codable, Sendable, Equatable {
  public var cpu: String?
  public var memory: String?
}

/// `NodeMetrics` of the `metrics.k8s.io` API. A node is cluster-scoped; the TypeScript marks the
/// class as namespaced.
public struct NodeMetrics: KubeModel {
  public static let resource = KubeResource(
    group: "metrics.k8s.io", version: "v1beta1", plural: "nodes", kind: "NodeMetrics", isNamespaced: false)

  public var kind: String?
  public var apiVersion: String?
  public var metadata: KubeMetadata
  public var timestamp: String?
  public var window: String?
  public var usage: MetricsUsage?
}

/// `PodMetrics` of the `metrics.k8s.io` API.
public struct PodMetrics: KubeModel {
  public struct Container: Codable, Sendable, Equatable {
    public var name: String
    public var usage: MetricsUsage?
  }

  public static let resource = KubeResource(
    group: "metrics.k8s.io", version: "v1beta1", plural: "pods", kind: "PodMetrics", isNamespaced: true)

  public var kind: String?
  public var apiVersion: String?
  public var metadata: KubeMetadata
  public var timestamp: String?
  public var window: String?
  public var containers: [Container]?
}

/// `SelfSubjectRulesReview` of the `authorization.k8s.io` API: created with a POST, and answered
/// with the rules of the current user.
public struct SelfSubjectRulesReview: KubeModel {
  public struct Spec: Codable, Sendable, Equatable { public var namespace: String? }

  public struct Status: Codable, Sendable, Equatable {
    public var resourceRules: [PolicyRule]?
    public var nonResourceRules: [PolicyRule]?
    public var incomplete: Bool?
  }

  public static let resource = KubeResource(
    group: "authorization.k8s.io", version: "v1", plural: "selfsubjectrulesreviews", kind: "SelfSubjectRulesReview",
    isNamespaced: false)

  public var kind: String?
  public var apiVersion: String?
  public var metadata: KubeMetadata
  public var spec: Spec?
  public var status: Status?

  /// `getResourceRules()`: each rule with its resources suffixed by the API group at the same
  /// index (the last group when there are fewer): `deployments.apps`, and `pods` for the core group.
  /// A rule without groups gives `pods.undefined`, as the TypeScript string concatenation does.
  public var resourceRules: [PolicyRule] { (status?.resourceRules ?? []).map(Self.normalized) }
  public var nonResourceRules: [PolicyRule] { (status?.nonResourceRules ?? []).map(Self.normalized) }

  private static func normalized(_ rule: PolicyRule) -> PolicyRule {
    let groups = rule.apiGroups ?? []
    return PolicyRule(
      verbs: rule.verbs ?? [], apiGroups: groups, resources: (rule.resources ?? []).enumerated().map { index, resource in
        // `apiGroups[index]`, else `apiGroups.slice(-1)[0]`; `undefined` joins as the text "undefined".
        let group = groups.indices.contains(index) ? groups[index] : groups.last
        return group == "" ? resource : "\(resource).\(group ?? "undefined")"
      }, resourceNames: rule.resourceNames ?? [], nonResourceURLs: rule.nonResourceURLs ?? [])
  }
}
