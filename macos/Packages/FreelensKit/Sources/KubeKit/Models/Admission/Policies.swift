/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation

public struct ParamKind: Codable, Sendable, Equatable {
  public var apiVersion: String?
  public var kind: String?
}

public struct NamedRuleWithOperations: Codable, Sendable, Equatable {
  public var apiGroups: [String]?
  public var apiVersions: [String]?
  public var resources: [String]?
  public var operations: [String]?
  public var scope: String?
  public var resourceNames: [String]?
}

public struct MatchResources: Codable, Sendable, Equatable {
  public var namespaceSelector: LabelSelector?
  public var objectSelector: LabelSelector?
  public var resourceRules: [NamedRuleWithOperations]?
  public var excludeResourceRules: [NamedRuleWithOperations]?
  public var matchPolicy: String?
}

public struct Validation: Codable, Sendable, Equatable {
  public var expression: String
  public var message: String?
  public var reason: String?
  public var messageExpression: String?
}

public struct AuditAnnotation: Codable, Sendable, Equatable {
  public var key: String
  public var valueExpression: String
}

public struct MatchCondition: Codable, Sendable, Equatable {
  public var name: String
  public var expression: String
}

public struct PolicyVariable: Codable, Sendable, Equatable {
  public var name: String
  public var expression: String
}

public struct ParamRef: Codable, Sendable, Equatable {
  public var name: String?
  public var namespace: String?
  public var selector: LabelSelector?
  public var parameterNotFoundAction: String?
}

public struct ValidatingAdmissionPolicySpec: Codable, Sendable, Equatable {
  public var paramKind: ParamKind?
  public var matchConstraints: MatchResources?
  public var validations: [Validation]?
  public var failurePolicy: String?
  public var auditAnnotations: [AuditAnnotation]?
  public var matchConditions: [MatchCondition]?
  public var variables: [PolicyVariable]?
}

public struct ValidatingAdmissionPolicyStatus: Codable, Sendable, Equatable {
  public struct ExpressionWarning: Codable, Sendable, Equatable {
    public var fieldRef: String
    public var warning: String
  }

  public struct TypeChecking: Codable, Sendable, Equatable {
    public var expressionWarnings: [ExpressionWarning]?
  }

  public var observedGeneration: Int?
  public var typeChecking: TypeChecking?
  public var conditions: [KubeCondition]?
}

/// `ValidatingAdmissionPolicy` of `packages/kube-object`.
public struct ValidatingAdmissionPolicy: KubeModel {
  public static let resource = KubeResource(
    group: "admissionregistration.k8s.io", version: "v1", plural: "validatingadmissionpolicies",
    kind: "ValidatingAdmissionPolicy", isNamespaced: false)

  public var kind: String?
  public var apiVersion: String?
  public var metadata: KubeMetadata
  public var spec: ValidatingAdmissionPolicySpec?
  public var status: ValidatingAdmissionPolicyStatus?

  public var validations: [Validation] { spec?.validations ?? [] }
  public var failurePolicy: String? { spec?.failurePolicy }
  public var paramKind: ParamKind? { spec?.paramKind }
  public var matchConstraints: MatchResources? { spec?.matchConstraints }
  public var matchConditions: [MatchCondition] { spec?.matchConditions ?? [] }
  public var variables: [PolicyVariable] { spec?.variables ?? [] }
  public var auditAnnotations: [AuditAnnotation] { spec?.auditAnnotations ?? [] }
  public var conditions: [KubeCondition] { status?.conditions ?? [] }
}

public struct ValidatingAdmissionPolicyBindingSpec: Codable, Sendable, Equatable {
  public var policyName: String?
  public var paramRef: ParamRef?
  public var matchResources: MatchResources?
  /// `Deny`, `Warn` or `Audit`.
  public var validationActions: [String]?
}

/// `ValidatingAdmissionPolicyBinding` of `packages/kube-object`.
public struct ValidatingAdmissionPolicyBinding: KubeModel {
  public static let resource = KubeResource(
    group: "admissionregistration.k8s.io", version: "v1", plural: "validatingadmissionpolicybindings",
    kind: "ValidatingAdmissionPolicyBinding", isNamespaced: false)

  public var kind: String?
  public var apiVersion: String?
  public var metadata: KubeMetadata
  public var spec: ValidatingAdmissionPolicyBindingSpec?

  public var policyName: String? { spec?.policyName }
  public var validationActions: [String] { spec?.validationActions ?? [] }
  public var paramRef: ParamRef? { spec?.paramRef }
  public var matchResources: MatchResources? { spec?.matchResources }
}

public struct Mutation: Codable, Sendable, Equatable {
  public struct Expression: Codable, Sendable, Equatable { public var expression: String? }

  /// `ApplyConfiguration` or `JSONPatch`.
  public var patchType: String?
  public var applyConfiguration: Expression?
  public var jsonPatch: Expression?
}

public struct MutatingAdmissionPolicySpec: Codable, Sendable, Equatable {
  public var paramKind: ParamKind?
  public var matchConstraints: MatchResources?
  public var variables: [PolicyVariable]?
  public var mutations: [Mutation]?
  public var failurePolicy: String?
  public var matchConditions: [MatchCondition]?
  public var reinvocationPolicy: String?
}

/// `MutatingAdmissionPolicy` of `packages/kube-object`.
public struct MutatingAdmissionPolicy: KubeModel {
  public static let resource = KubeResource(
    group: "admissionregistration.k8s.io", version: "v1", plural: "mutatingadmissionpolicies",
    kind: "MutatingAdmissionPolicy", isNamespaced: false)
  // Served as v1alpha1 or v1beta1 behind a feature gate before Kubernetes 1.36.
  public static let versionOptions = KubeVersionOptions(checkPreferredVersion: true)

  public var kind: String?
  public var apiVersion: String?
  public var metadata: KubeMetadata
  public var spec: MutatingAdmissionPolicySpec?

  public var mutations: [Mutation] { spec?.mutations ?? [] }
  public var failurePolicy: String? { spec?.failurePolicy }
  public var reinvocationPolicy: String? { spec?.reinvocationPolicy }
  public var paramKind: ParamKind? { spec?.paramKind }
  public var matchConstraints: MatchResources? { spec?.matchConstraints }
  public var matchConditions: [MatchCondition] { spec?.matchConditions ?? [] }
  public var variables: [PolicyVariable] { spec?.variables ?? [] }
}

public struct MutatingAdmissionPolicyBindingSpec: Codable, Sendable, Equatable {
  public var policyName: String?
  public var paramRef: ParamRef?
  public var matchResources: MatchResources?
}

/// `MutatingAdmissionPolicyBinding` of `packages/kube-object`.
public struct MutatingAdmissionPolicyBinding: KubeModel {
  public static let resource = KubeResource(
    group: "admissionregistration.k8s.io", version: "v1", plural: "mutatingadmissionpolicybindings",
    kind: "MutatingAdmissionPolicyBinding", isNamespaced: false)
  // Served as v1alpha1 or v1beta1 behind a feature gate before Kubernetes 1.36.
  public static let versionOptions = KubeVersionOptions(checkPreferredVersion: true)

  public var kind: String?
  public var apiVersion: String?
  public var metadata: KubeMetadata
  public var spec: MutatingAdmissionPolicyBindingSpec?

  public var policyName: String? { spec?.policyName }
  public var paramRef: ParamRef? { spec?.paramRef }
  public var matchResources: MatchResources? { spec?.matchResources }
}
