/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation

public struct ServiceReference: Codable, Sendable, Equatable {
  public var namespace: String?
  public var name: String
  public var path: String?
  public var port: IntOrString?
}

public struct WebhookClientConfig: Codable, Sendable, Equatable {
  public var url: String?
  public var service: ServiceReference?
  public var caBundle: String?
}

public struct RuleWithOperations: Codable, Sendable, Equatable {
  public var apiGroups: [String]?
  public var apiVersions: [String]?
  public var resources: [String]?
  /// `CREATE`, `UPDATE`, `DELETE` or `CONNECT`.
  public var operations: [String]?
  public var scope: String?
}

public struct Webhook: Codable, Sendable, Equatable {
  public var name: String
  public var clientConfig: WebhookClientConfig?
  public var rules: [RuleWithOperations]?
  public var admissionReviewVersions: [String]?
  public var timeoutSeconds: Int?
  public var failurePolicy: String?
  public var matchPolicy: String?
  public var namespaceSelector: LabelSelector?
  public var objectSelector: LabelSelector?
  public var sideEffects: String?
  public var reinvocationPolicy: String?
}

/// `MutatingWebhookConfiguration` of `packages/kube-object`. It is cluster-scoped; the TypeScript
/// types its metadata as namespaced, but `namespaced` of the class is `false`.
public struct MutatingWebhookConfiguration: KubeModel {
  public static let resource = KubeResource(
    group: "admissionregistration.k8s.io", version: "v1", plural: "mutatingwebhookconfigurations",
    kind: "MutatingWebhookConfiguration", isNamespaced: false)

  public var kind: String?
  public var apiVersion: String?
  public var metadata: KubeMetadata
  public var webhooks: [Webhook]?

  /// `getClientConfig()`: the client config of the first webhook that calls the service.
  public func clientConfig(serviceName: String, serviceNamespace: String) -> WebhookClientConfig? {
    (webhooks ?? []).first {
      $0.clientConfig?.service?.name == serviceName && $0.clientConfig?.service?.namespace == serviceNamespace
    }?.clientConfig
  }
}

/// `ValidatingWebhookConfiguration` of `packages/kube-object`.
public struct ValidatingWebhookConfiguration: KubeModel {
  public static let resource = KubeResource(
    group: "admissionregistration.k8s.io", version: "v1", plural: "validatingwebhookconfigurations",
    kind: "ValidatingWebhookConfiguration", isNamespaced: false)

  public var kind: String?
  public var apiVersion: String?
  public var metadata: KubeMetadata
  public var webhooks: [Webhook]?
}
