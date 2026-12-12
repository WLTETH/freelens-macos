/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation

/// `ConfigMap` of `packages/kube-object`.
public struct ConfigMap: KubeModel {
  public static let resource = KubeResource(
    group: "", version: "v1", plural: "configmaps", kind: "ConfigMap", isNamespaced: true)

  public var kind: String?
  public var apiVersion: String?
  public var metadata: KubeMetadata
  public var data: [String: String]?
  public var binaryData: [String: String]?
  public var immutable: Bool?

  /// `getKeys()`.
  public var keys: [String] { JSKeyOrder.keys(data ?? [:]) }
}

/// `SecretType`: the types the add dialog offers; a secret may have any other.
public enum SecretType {
  public static let opaque = "Opaque"
  public static let serviceAccountToken = "kubernetes.io/service-account-token"
  public static let dockercfg = "kubernetes.io/dockercfg"
  public static let dockerConfigJson = "kubernetes.io/dockerconfigjson"
  public static let basicAuth = "kubernetes.io/basic-auth"
  public static let sshAuth = "kubernetes.io/ssh-auth"
  public static let tls = "kubernetes.io/tls"
  public static let bootstrapToken = "bootstrap.kubernetes.io/token"
}

/// `Secret` of `packages/kube-object`. The values of `data` are base64, as sent.
public struct Secret: KubeModel {
  public static let resource = KubeResource(
    group: "", version: "v1", plural: "secrets", kind: "Secret", isNamespaced: true)

  public var kind: String?
  public var apiVersion: String?
  public var metadata: KubeMetadata
  public var type: String?
  public var data: [String: String]?
  public var immutable: Bool?

  public var keys: [String] { JSKeyOrder.keys(data ?? [:]) }
  public var token: String? { data?["token"] }
}

/// `ServiceAccount` of `packages/kube-object`.
public struct ServiceAccount: KubeModel {
  public static let resource = KubeResource(
    group: "", version: "v1", plural: "serviceaccounts", kind: "ServiceAccount", isNamespaced: true)

  public var kind: String?
  public var apiVersion: String?
  public var metadata: KubeMetadata
  public var automountServiceAccountToken: Bool?
  public var imagePullSecrets: [LocalObjectReference]?
  public var secrets: [ObjectReference]?
}

public struct ResourceQuotaScopeSelector: Codable, Sendable, Equatable {
  public struct Expression: Codable, Sendable, Equatable {
    public var `operator`: String
    public var scopeName: String
    public var values: [String]?
  }

  public var matchExpressions: [Expression]?
}

public struct ResourceQuotaSpec: Codable, Sendable, Equatable {
  public var hard: [String: String]?
  public var scopeSelector: ResourceQuotaScopeSelector?
}

public struct ResourceQuotaStatus: Codable, Sendable, Equatable {
  public var hard: [String: String]?
  public var used: [String: String]?
}

/// `ResourceQuota` of `packages/kube-object`.
public struct ResourceQuota: KubeModel {
  public static let resource = KubeResource(
    group: "", version: "v1", plural: "resourcequotas", kind: "ResourceQuota", isNamespaced: true)

  public var kind: String?
  public var apiVersion: String?
  public var metadata: KubeMetadata
  public var spec: ResourceQuotaSpec?
  public var status: ResourceQuotaStatus?

  /// `getScopeSelector()`.
  public var scopeSelector: [ResourceQuotaScopeSelector.Expression] { spec?.scopeSelector?.matchExpressions ?? [] }
}

/// One entry of `spec.limits` of a limit range: `type`, and for each of `max`, `min`,
/// `default`, `defaultRequest` and `maxLimitRequestRatio` the value of each resource.
public struct LimitRangeItem: Codable, Sendable, Equatable {
  public var type: String
  public var max: [String: String]?
  public var min: [String: String]?
  public var `default`: [String: String]?
  public var defaultRequest: [String: String]?
  public var maxLimitRequestRatio: [String: String]?
}

public struct LimitRangeSpec: Codable, Sendable, Equatable {
  public var limits: [LimitRangeItem]?
}

/// `LimitRange` of `packages/kube-object`.
public struct LimitRange: KubeModel {
  public static let resource = KubeResource(
    group: "", version: "v1", plural: "limitranges", kind: "LimitRange", isNamespaced: true)

  public var kind: String?
  public var apiVersion: String?
  public var metadata: KubeMetadata
  public var spec: LimitRangeSpec?

  private func limits(_ type: String) -> [LimitRangeItem] { (spec?.limits ?? []).filter { $0.type == type } }

  public var containerLimits: [LimitRangeItem] { limits("Container") }
  public var podLimits: [LimitRangeItem] { limits("Pod") }
  public var pvcLimits: [LimitRangeItem] { limits("PersistentVolumeClaim") }
}

/// `ComponentStatus` of `packages/kube-object`.
public struct ComponentStatus: KubeModel {
  public struct Condition: Codable, Sendable, Equatable {
    public var type: String
    public var status: String
    public var message: String?
  }

  public static let resource = KubeResource(
    group: "", version: "v1", plural: "componentstatuses", kind: "ComponentStatus", isNamespaced: false)

  public var kind: String?
  public var apiVersion: String?
  public var metadata: KubeMetadata
  public var conditions: [Condition]?

  /// `getTruthyConditions()`.
  public var truthyConditions: [Condition] { (conditions ?? []).filter { $0.status == "True" } }
}
