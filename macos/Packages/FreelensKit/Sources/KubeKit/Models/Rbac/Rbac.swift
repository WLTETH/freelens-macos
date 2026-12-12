/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation

public struct PolicyRule: Codable, Sendable, Equatable {
  public var verbs: [String]?
  public var apiGroups: [String]?
  public var resources: [String]?
  public var resourceNames: [String]?
  public var nonResourceURLs: [String]?
}

public struct RoleRef: Codable, Sendable, Equatable {
  public var apiGroup: String?
  public var kind: String
  public var name: String
}

/// A subject of a binding. `kind` is `Group`, `ServiceAccount` or `User`.
public struct Subject: Codable, Sendable, Equatable {
  public var apiGroup: String?
  public var kind: String
  public var name: String
  public var namespace: String?
}

extension Sequence where Element == Subject {
  /// `getSubjectNames()`.
  var subjectNames: String { map(\.name).joined(separator: ", ") }

  /// `getSubjectTypes()`: the kinds without repeats, sorted.
  var subjectTypes: String { Set(map(\.kind)).sorted().joined(separator: ", ") }
}

/// `Role` of `packages/kube-object`.
public struct Role: KubeModel {
  public static let resource = KubeResource(
    group: "rbac.authorization.k8s.io", version: "v1", plural: "roles", kind: "Role", isNamespaced: true)

  public var kind: String?
  public var apiVersion: String?
  public var metadata: KubeMetadata
  public var rules: [PolicyRule]?
}

/// `RoleBinding` of `packages/kube-object`.
public struct RoleBinding: KubeModel {
  public static let resource = KubeResource(
    group: "rbac.authorization.k8s.io", version: "v1", plural: "rolebindings", kind: "RoleBinding", isNamespaced: true)

  public var kind: String?
  public var apiVersion: String?
  public var metadata: KubeMetadata
  public var subjects: [Subject]?
  public var roleRef: RoleRef?

  public var subjectNames: String { (subjects ?? []).subjectNames }
  public var subjectTypes: String { (subjects ?? []).subjectTypes }
}

public struct AggregationRule: Codable, Sendable, Equatable {
  public var clusterRoleSelectors: [LabelSelector]?
}

/// `ClusterRole` of `packages/kube-object`.
public struct ClusterRole: KubeModel {
  public static let resource = KubeResource(
    group: "rbac.authorization.k8s.io", version: "v1", plural: "clusterroles", kind: "ClusterRole", isNamespaced: false)

  public var kind: String?
  public var apiVersion: String?
  public var metadata: KubeMetadata
  public var rules: [PolicyRule]?
  public var aggregationRule: AggregationRule?
}

/// `ClusterRoleBinding` of `packages/kube-object`.
public struct ClusterRoleBinding: KubeModel {
  public static let resource = KubeResource(
    group: "rbac.authorization.k8s.io", version: "v1", plural: "clusterrolebindings", kind: "ClusterRoleBinding",
    isNamespaced: false)

  public var kind: String?
  public var apiVersion: String?
  public var metadata: KubeMetadata
  public var subjects: [Subject]?
  public var roleRef: RoleRef?

  public var subjectNames: String { (subjects ?? []).subjectNames }
  public var subjectTypes: String { (subjects ?? []).subjectTypes }
}
