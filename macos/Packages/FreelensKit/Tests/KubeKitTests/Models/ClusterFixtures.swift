/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation

@testable import KubeKit

extension ModelFixtures {
  /// Admission, custom resource definitions, scheduling, metrics and the rest.
  static let clusterTypes: [any KubeModel.Type] = [
    MutatingWebhookConfiguration.self, ValidatingWebhookConfiguration.self, ValidatingAdmissionPolicy.self,
    ValidatingAdmissionPolicyBinding.self, MutatingAdmissionPolicy.self, MutatingAdmissionPolicyBinding.self,
    CustomResourceDefinition.self, PriorityClass.self, RuntimeClass.self, Lease.self, PodSecurityPolicy.self,
    ClusterAPIObject.self, NodeMetrics.self, PodMetrics.self, SelfSubjectRulesReview.self,
  ]

  private static let admission = "admissionregistration.k8s.io/v1"

  static let clusterJSON: [String: String] = [
    "MutatingWebhookConfiguration": object(
      "MutatingWebhookConfiguration", admission, namespace: nil,
      #","webhooks":[{"name":"w.example","clientConfig":{"service":{"namespace":"ns","name":"svc","port":443}},"rules":[{"operations":["CREATE"],"apiGroups":[""],"resources":["pods"]}]}]"#),
    "ValidatingWebhookConfiguration": object(
      "ValidatingWebhookConfiguration", admission, namespace: nil, #","webhooks":[{"name":"w.example","clientConfig":{"url":"https://x"}}]"#),
    "ValidatingAdmissionPolicy": object(
      "ValidatingAdmissionPolicy", admission, namespace: nil,
      #","spec":{"failurePolicy":"Fail","validations":[{"expression":"object.spec.replicas <= 5","message":"too many"}]}"#),
    "ValidatingAdmissionPolicyBinding": object(
      "ValidatingAdmissionPolicyBinding", admission, namespace: nil, #","spec":{"policyName":"p","validationActions":["Deny"]}"#),
    "MutatingAdmissionPolicy": object(
      "MutatingAdmissionPolicy", admission, namespace: nil,
      #","spec":{"mutations":[{"patchType":"JSONPatch","jsonPatch":{"expression":"[]"}}],"reinvocationPolicy":"Never"}"#),
    "MutatingAdmissionPolicyBinding": object(
      "MutatingAdmissionPolicyBinding", admission, namespace: nil, #","spec":{"policyName":"p"}"#),
    "CustomResourceDefinition": object(
      "CustomResourceDefinition", "apiextensions.k8s.io/v1", namespace: nil,
      #","spec":{"group":"example.com","scope":"Namespaced","names":{"kind":"Widget","plural":"widgets"},"versions":[{"name":"v1","served":true,"storage":true,"additionalPrinterColumns":[{"name":"Size","type":"integer","jsonPath":".spec.size"}]}]},"status":{"storedVersions":["v1"]}"#),
    "PriorityClass": object("PriorityClass", "scheduling.k8s.io/v1", namespace: nil, #","value":1000,"globalDefault":false"#),
    "RuntimeClass": object("RuntimeClass", "node.k8s.io/v1", namespace: nil, #","handler":"runc""#),
    "Lease": object("Lease", "coordination.k8s.io/v1", #","spec":{"holderIdentity":"node-1","leaseDurationSeconds":40}"#),
    "PodSecurityPolicy": object("PodSecurityPolicy", "policy/v1beta1", namespace: nil, #","spec":{"privileged":true,"volumes":["*"]}"#),
    "Cluster": object("Cluster", "cluster.k8s.io/v1alpha1", #","status":{"apiEndpoints":[{"host":"h","port":"443"}]}"#),
    "NodeMetrics": object(
      "NodeMetrics", "metrics.k8s.io/v1beta1", namespace: nil, #","timestamp":"2026-01-01T00:00:00Z","window":"30s","usage":{"cpu":"100m","memory":"1Gi"}"#),
    "PodMetrics": object(
      "PodMetrics", "metrics.k8s.io/v1beta1", #","containers":[{"name":"c","usage":{"cpu":"1m","memory":"1Mi"}}]"#),
    "SelfSubjectRulesReview": object(
      "SelfSubjectRulesReview", "authorization.k8s.io/v1", namespace: nil, #","status":{"resourceRules":[{"verbs":["get"],"apiGroups":[""],"resources":["pods"]}],"incomplete":false}"#),
  ]
}
