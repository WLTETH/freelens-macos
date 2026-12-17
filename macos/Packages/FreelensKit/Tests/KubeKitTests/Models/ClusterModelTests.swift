/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation
import Testing

@testable import KubeKit

@Suite struct ClusterModelTests {
  private func crd(_ apiVersion: String, _ spec: String) throws -> CustomResourceDefinition {
    try decode(
      CustomResourceDefinition.self,
      #"{"apiVersion":"\#(apiVersion)","metadata":{"name":"widgets.example.com"},"spec":\#(spec)}"#)
  }

  private let names = #""group":"example.com","scope":"Namespaced","names":{"kind":"Widget","plural":"widgets"}"#

  @Test func kindsDeclareTheVersionOptionsOfTheirTypeScriptApi() {
    let checks = KubeVersionOptions(checkPreferredVersion: true)
    #expect(CustomResourceDefinition.versionOptions == checks)
    #expect(MutatingAdmissionPolicy.versionOptions == checks)
    #expect(MutatingAdmissionPolicyBinding.versionOptions == checks)
    #expect(ValidatingAdmissionPolicy.versionOptions == .fixed)
  }

  @Test func crdResourceUrlIsTheCustomResourcesRoute() throws {
    #expect(try crd("apiextensions.k8s.io/v1", #"{\#(names)}"#).resourceUrl == "/crd/example.com/widgets")
  }

  @Test func runtimeClassListsMapsInJavaScriptOrder() throws {
    let runtime = try decode(
      RuntimeClass.self,
      #"{"metadata":{"name":"r"},"overhead":{"podFixed":{"b":"1","10":"x","9":"y"}},"scheduling":{"nodeSelector":{"10":"x","9":"y"}}}"#)
    #expect(runtime.podFixed == "9: y, 10: x, b: 1")
    #expect(runtime.nodeSelectors == ["9: y", "10: x"])
  }

  @Test func crdPrefersTheStorageVersionWhenItIsServed() throws {
    let object = try crd(
      "apiextensions.k8s.io/v1",
      #"{\#(names),"versions":[{"name":"v2","served":true,"storage":false},{"name":"v1","served":true,"storage":true}]}"#)
    #expect(object.version == "v1")
    #expect(object.resourceApiBase() == "/apis/example.com/v1/widgets")
    #expect(object.resourceApiBase(version: "v2") == "/apis/example.com/v2/widgets")
    #expect(object.isNamespaced && object.resourceTitle == "Widgets" && object.resourceKind == "Widget")
    let resource = try #require(object.customResource())
    #expect(resource.collectionPath(namespace: "ns") == "/apis/example.com/v1/namespaces/ns/widgets")
  }

  @Test func crdFallsBackToTheNewestServedVersion() throws {
    let object = try crd(
      "apiextensions.k8s.io/v1",
      #"""
      {\#(names),"versions":[{"name":"v1alpha1","served":true,"storage":false},{"name":"v1beta2","served":true,"storage":false},
      {"name":"v1","served":true,"storage":false},{"name":"v2","served":false,"storage":true},{"name":"zeta","served":true},{"name":"alpha","served":true}]}
      """#)
    #expect(object.servedVersions.map(\.name) == ["v1", "v1beta2", "v1alpha1", "alpha", "zeta"])
    #expect(object.version == "v1")
    #expect(object.versions == ["v1alpha1", "v1beta2", "v1", "v2", "zeta", "alpha"])

    let onlyStorage = try crd("apiextensions.k8s.io/v1", #"{\#(names),"versions":[{"name":"v3","served":false,"storage":true}]}"#)
    #expect(onlyStorage.version == "v3")
    #expect(try crd("apiextensions.k8s.io/v1", #"{\#(names)}"#).preferredVersion == nil)
    #expect(try crd("example.com/v9", #"{\#(names),"versions":[{"name":"v1","served":true,"storage":true}]}"#).preferredVersion == nil)
  }

  @Test func crdOrdersVersionsByKubernetesPriority() {
    let sorted = ["v1alpha1", "foo", "v10", "v2beta1", "v2", "v11beta2", "bar", "v1"].sorted {
      CustomResourceDefinition.hasPriority($0, over: $1)
    }
    #expect(sorted == ["v10", "v2", "v1", "v11beta2", "v2beta1", "v1alpha1", "bar", "foo"])
  }

  @Test func crdReadsTheLegacyV1Beta1Shape() throws {
    let object = try crd(
      "apiextensions.k8s.io/v1beta1",
      #"{\#(names),"version":"v1beta1","additionalPrinterColumns":[{"name":"Size","type":"integer","JSONPath":".spec.size"},{"name":"Age","type":"date","JSONPath":".metadata.creationTimestamp"}]}"#)
    #expect(object.version == "v1beta1")
    #expect(object.printerColumns().map(\.name) == ["Size"])
    #expect(object.printerColumns().first?.jsonPath == ".spec.size")
  }

  @Test func crdPrinterColumnsSkipAgeAndPrioritisedOnes() throws {
    let object = try crd(
      "apiextensions.k8s.io/v1",
      #"""
      {\#(names),"versions":[{"name":"v1","served":true,"storage":true,"additionalPrinterColumns":[
      {"name":"Age","jsonPath":".a"},{"name":"Size","jsonPath":".b"},{"name":"Wide","jsonPath":".c","priority":1}]}]}
      """#)
    #expect(object.printerColumns().map(\.name) == ["Size", "Wide"])
    #expect(object.printerColumns(ignorePriority: false).map(\.name) == ["Size"])
  }

  @Test func crdKeepsTheSchemaAndStoredVersions() throws {
    let object = try decode(
      CustomResourceDefinition.self,
      #"""
      {"apiVersion":"apiextensions.k8s.io/v1","metadata":{"name":"w"},"spec":{\#(names),"conversion":{"strategy":"None"},
      "versions":[{"name":"v1","served":true,"storage":true,"schema":{"openAPIV3Schema":{"type":"object"}}}]},
      "status":{"storedVersions":["v1","v2"],"conditions":[{"type":"Established","status":"True"}]}}
      """#)
    #expect(object.storedVersions == "v1, v2")
    #expect(object.preferredVersion?.schema?.openAPIV3Schema?["type"]?.stringValue == "object")
    #expect(object.spec?.conversion?["strategy"]?.stringValue == "None")
    #expect(object.conditions.map(\.isReady) == [true])
  }

  @Test func webhookConfigurationFindsTheClientOfAService() throws {
    let configuration = try decode(
      MutatingWebhookConfiguration.self,
      #"""
      {"metadata":{"name":"m"},"webhooks":[{"name":"a","clientConfig":{"url":"https://x"}},
      {"name":"b","clientConfig":{"service":{"name":"svc","namespace":"ns","path":"/m"}}}]}
      """#)
    #expect(configuration.clientConfig(serviceName: "svc", serviceNamespace: "ns")?.service?.path == "/m")
    #expect(configuration.clientConfig(serviceName: "svc", serviceNamespace: "other") == nil)
  }

  @Test func admissionPoliciesExposeTheirParts() throws {
    let policy = try decode(
      ValidatingAdmissionPolicy.self,
      #"""
      {"metadata":{"name":"p"},"spec":{"failurePolicy":"Fail","paramKind":{"apiVersion":"v1","kind":"ConfigMap"},
      "validations":[{"expression":"true"}],"variables":[{"name":"v","expression":"1"}],
      "matchConditions":[{"name":"m","expression":"true"}],"auditAnnotations":[{"key":"k","valueExpression":"'x'"}]},
      "status":{"conditions":[{"type":"TypeChecked","status":"True"}]}}
      """#)
    #expect(policy.failurePolicy == "Fail" && policy.paramKind?.kind == "ConfigMap")
    #expect(policy.validations.count == 1 && policy.variables.count == 1 && policy.matchConditions.count == 1)
    #expect(policy.auditAnnotations.count == 1 && policy.conditions.count == 1)
    #expect(try decode(ValidatingAdmissionPolicy.self, #"{"metadata":{"name":"p"}}"#).validations == [])

    let binding = try decode(
      ValidatingAdmissionPolicyBinding.self,
      #"{"metadata":{"name":"b"},"spec":{"policyName":"p","validationActions":["Deny","Warn"],"paramRef":{"name":"cfg","parameterNotFoundAction":"Allow"}}}"#)
    #expect(binding.policyName == "p" && binding.validationActions == ["Deny", "Warn"] && binding.paramRef?.name == "cfg")

    let mutating = try decode(
      MutatingAdmissionPolicy.self,
      #"{"metadata":{"name":"m"},"spec":{"mutations":[{"patchType":"ApplyConfiguration","applyConfiguration":{"expression":"x"}}],"failurePolicy":"Ignore"}}"#)
    #expect(mutating.mutations.first?.applyConfiguration?.expression == "x" && mutating.failurePolicy == "Ignore")
    let mutatingBinding = try decode(MutatingAdmissionPolicyBinding.self, #"{"metadata":{"name":"b"},"spec":{"policyName":"m"}}"#)
    #expect(mutatingBinding.policyName == "m")
  }

  @Test func schedulingAndRuntimeClasses() throws {
    let priority = try decode(PriorityClass.self, #"{"metadata":{"name":"p"},"value":5}"#)
    #expect(priority.globalDefaultFlag == "false" && priority.effectivePreemptionPolicy == "PreemptLowerPriority")
    let never = try decode(PriorityClass.self, #"{"metadata":{"name":"p"},"globalDefault":true,"preemptionPolicy":"Never"}"#)
    #expect(never.globalDefaultFlag == "true" && never.effectivePreemptionPolicy == "Never")

    let runtime = try decode(
      RuntimeClass.self,
      #"{"metadata":{"name":"r"},"handler":"runc","overhead":{"podFixed":{"memory":"120Mi","cpu":"250m"}},"scheduling":{"nodeSelector":{"b":"2","a":"1"},"tolerations":[{"key":"k"}]}}"#)
    #expect(runtime.podFixed == "cpu: 250m, memory: 120Mi")
    #expect(runtime.nodeSelectors == ["a: 1", "b: 2"] && runtime.tolerations.count == 1)
    #expect(try decode(RuntimeClass.self, #"{"metadata":{"name":"r"}}"#).podFixed == "")

    let lease = try decode(Lease.self, #"{"metadata":{"name":"l"},"spec":{"holderIdentity":"me","renewTime":"t"}}"#)
    #expect(lease.holderIdentity == "me" && lease.renewTime == "t" && lease.acquireTime == "")
  }

  @Test func podSecurityPolicyRules() throws {
    let policy = try decode(
      PodSecurityPolicy.self,
      #"{"metadata":{"name":"p"},"spec":{"privileged":true,"volumes":["secret"],"runAsUser":{"rule":"MustRunAsNonRoot"},"seLinux":{"rule":"RunAsAny"}}}"#)
    #expect(policy.isPrivileged && policy.volumes == ["secret"])
    #expect(policy.rules.runAsUser == "MustRunAsNonRoot" && policy.rules.seLinux == "RunAsAny" && policy.rules.fsGroup == "")
    #expect(try !decode(PodSecurityPolicy.self, #"{"metadata":{"name":"p"}}"#).isPrivileged)
  }

  @Test func clusterAPIStatus() throws {
    func status(_ json: String) throws -> String { try decode(ClusterAPIObject.self, json).phase }
    #expect(try status(#"{"metadata":{"name":"c","deletionTimestamp":"2026-01-01T00:00:00Z"},"status":{}}"#) == "Removing")
    #expect(try status(#"{"metadata":{"name":"c"}}"#) == "Creating")
    #expect(try status(#"{"metadata":{"name":"c"},"status":{"errorMessage":"boom"}}"#) == "Error")
    #expect(try status(#"{"metadata":{"name":"c"},"status":{"apiEndpoints":[]}}"#) == "Active")
  }

  @Test func metricsAndRulesReviews() throws {
    let node = try decode(NodeMetrics.self, #"{"metadata":{"name":"n"},"usage":{"cpu":"250m","memory":"1Gi"}}"#)
    #expect(KubeQuantity.cpuCores(node.usage?.cpu ?? "") == 0.25 && KubeQuantity.bytes(node.usage?.memory ?? "") == 1_073_741_824)
    let pod = try decode(PodMetrics.self, #"{"metadata":{"name":"p"},"containers":[{"name":"c","usage":{"cpu":"1m"}}]}"#)
    #expect(pod.containers?.first?.name == "c")

    let review = try decode(
      SelfSubjectRulesReview.self,
      #"""
      {"metadata":{"name":"r"},"status":{"resourceRules":[
      {"verbs":["get"],"apiGroups":["","apps"],"resources":["pods","deployments","replicasets"]},{"verbs":["list"],"resources":["x"]}],
      "nonResourceRules":[{"verbs":["get"],"nonResourceURLs":["/healthz"]}]}}
      """#)
    #expect(review.resourceRules.first?.resources == ["pods", "deployments.apps", "replicasets.apps"])
    #expect(review.resourceRules.last?.resources == ["x.undefined"] && review.resourceRules.last?.apiGroups == [])
    #expect(review.nonResourceRules.first?.nonResourceURLs == ["/healthz"] && review.nonResourceRules.first?.resources == [])
  }
}
