/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation
import Testing

@testable import KubeKit

@Suite struct NetworkModelTests {
  private let ingress =
    #"""
    {"metadata":{"name":"i"},"spec":{"tls":[{"secretName":"cert"}],"rules":[
    {"host":"a.example","http":{"paths":[{"path":"/api","backend":{"service":{"name":"web","port":{"number":80}}}},
    {"backend":{"service":{"name":"web","port":{"name":"http"}}}}]}},
    {"http":{"paths":[{"path":"/old","backend":{"serviceName":"legacy","servicePort":8080}},{"path":"/none"}]}},
    {"host":"b.example"}]},
    "status":{"loadBalancer":{"ingress":[{"ip":"1.2.3.4"},{"hostname":"lb","ip":"5.6.7.8"}]}}}
    """#

  @Test func ingressKindsDeclareTheirExtensionsFallback() {
    #expect(
      Ingress.versionOptions
        == KubeVersionOptions(checkPreferredVersion: true, fallbackApiBases: ["/apis/extensions/v1beta1/ingresses"]))
    #expect(
      IngressClass.versionOptions
        == KubeVersionOptions(checkPreferredVersion: true, fallbackApiBases: ["/apis/extensions/v1beta1/ingressclasses"]))
    #expect(Role.versionOptions == .fixed)
  }

  @Test func ingressComputesRoutes() throws {
    let object = try decode(Ingress.self, ingress)
    #expect(
      object.routes == [
        "https://a.example/api ⇢ web:80", "https://a.example/ ⇢ web:http", "https://*/old ⇢ legacy:8080",
        "https://*/none ⇢ <unknown>",
      ])
    #expect(object.routeDeclarations.map(\.displayAsLink) == [true, true, false, false])
    #expect(object.hosts == ["a.example", "b.example"])
    #expect(object.ports == "80, 443")
    #expect(object.loadBalancers == ["1.2.3.4", "lb"])
  }

  @Test func ingressWithoutTLSUsesHTTP() throws {
    let object = try decode(
      Ingress.self,
      #"{"metadata":{"name":"i","annotations":{"kubernetes.io/ingress.class":"nginx"}},"spec":{"rules":[{"host":"h","http":{"paths":[{"backend":{"service":{"name":"s","port":{"number":1}}}}]}}]}}"#)
    #expect(object.routes == ["http://h/ ⇢ s:1"])
    #expect(object.ingressClassName == "nginx")
    #expect(try decode(Ingress.self, #"{"metadata":{"name":"i"},"spec":{"ingressClassName":"c"}}"#).ingressClassName == "c")
  }

  @Test func ingressDefaultBackendPortsAndServiceNamePort() throws {
    let modern = try decode(
      Ingress.self, #"{"metadata":{"name":"i"},"spec":{"defaultBackend":{"service":{"name":"s","port":{"number":9090}}}}}"#)
    #expect(modern.ports == "9090")
    let found = try #require(modern.serviceNamePort)
    #expect(found.serviceName == "s" && found.servicePort == .int(9090))

    let named = try decode(
      Ingress.self, #"{"metadata":{"name":"i"},"spec":{"defaultBackend":{"service":{"name":"s","port":{"name":"web"}}}}}"#)
    #expect(named.serviceNamePort?.servicePort == .string("web"))
    #expect(named.ports == "")

    let legacy = try decode(Ingress.self, #"{"metadata":{"name":"i"},"spec":{"backend":{"serviceName":"l","servicePort":"http"}}}"#)
    #expect(legacy.serviceNamePort?.serviceName == "l")
    // `Number("http")` is NaN.
    #expect(legacy.ports == "NaN")
    #expect(try decode(Ingress.self, #"{"metadata":{"name":"i"}}"#).serviceNamePort == nil)
  }

  @Test func ingressClassAndNetworkPolicy() throws {
    let `class` = try decode(
      IngressClass.self,
      #"{"metadata":{"name":"c","annotations":{"ingressclass.kubernetes.io/is-default-class":"true"}},"spec":{"controller":"x/y"}}"#)
    #expect(`class`.isDefault && `class`.controller == "x/y")
    #expect(try !decode(IngressClass.self, #"{"metadata":{"name":"c"}}"#).isDefault)

    let policy = try decode(
      NetworkPolicy.self,
      #"{"metadata":{"name":"p"},"spec":{"podSelector":{"matchLabels":{"b":"2","a":"1"}},"policyTypes":["Ingress","Egress"],"egress":[{"to":[{"podSelector":{}}]}]}}"#)
    #expect(policy.matchLabels == ["a:1", "b:2"] && policy.types == ["Ingress", "Egress"])
    #expect(policy.spec?.egress?.first?.to?.count == 1)
    let bare = try decode(NetworkPolicy.self, #"{"metadata":{"name":"p"}}"#)
    #expect(bare.matchLabels == [] && bare.types == [])
  }

  @Test func endpointSliceFormatsPortsAndAddresses() throws {
    let slice = try decode(
      EndpointSlice.self,
      #"{"metadata":{"name":"e"},"addressType":"IPv4","endpoints":[{"addresses":["10.0.0.1","10.0.0.2"]},{"addresses":["10.0.0.3"]}],"ports":[{"port":80},{"port":53,"protocol":"UDP"}]}"#)
    #expect(slice.portsString == "80/TCP, 53/UDP")
    #expect(slice.endpointsString == "10.0.0.1, 10.0.0.2, 10.0.0.3")
    let empty = try decode(EndpointSlice.self, #"{"metadata":{"name":"e"},"endpoints":null,"ports":null}"#)
    #expect(empty.portsString == "" && empty.endpointsString == "")
  }

  @Test func bindingsListSubjects() throws {
    let binding = try decode(
      RoleBinding.self,
      #"{"metadata":{"name":"b"},"subjects":[{"kind":"User","name":"zed"},{"kind":"Group","name":"ops"},{"kind":"User","name":"amy"}],"roleRef":{"kind":"Role","name":"r"}}"#)
    #expect(binding.subjectNames == "zed, ops, amy")
    #expect(binding.subjectTypes == "Group, User")
    #expect(binding.roleRef?.name == "r")
    let cluster = try decode(ClusterRoleBinding.self, #"{"metadata":{"name":"b"}}"#)
    #expect(cluster.subjectNames == "" && cluster.subjectTypes == "")
  }

  @Test func rolesKeepTheirRules() throws {
    let role = try decode(
      ClusterRole.self,
      #"{"metadata":{"name":"r"},"rules":[{"verbs":["get","list"],"apiGroups":[""],"resources":["pods"],"resourceNames":["a"]},{"verbs":["get"],"nonResourceURLs":["/healthz"]}]}"#)
    #expect(role.rules?.count == 2 && role.rules?.first?.verbs == ["get", "list"])
    #expect(role.rules?.last?.nonResourceURLs == ["/healthz"])
    #expect(try decode(Role.self, #"{"metadata":{"name":"r"}}"#).rules == nil)
  }

  @Test func storageClassDefaults() throws {
    let bare = try decode(StorageClass.self, #"{"metadata":{"name":"s"},"provisioner":"p"}"#)
    #expect(bare.reclaimPolicy == "Delete" && bare.bindingMode == "-" && !bare.isDefault)
    let full = try decode(
      StorageClass.self,
      #"{"metadata":{"name":"s","annotations":{"storageclass.beta.kubernetes.io/is-default-class":"true"}},"provisioner":"p","reclaimPolicy":"Retain","volumeBindingMode":"WaitForFirstConsumer","allowVolumeExpansion":true}"#)
    #expect(full.reclaimPolicy == "Retain" && full.bindingMode == "WaitForFirstConsumer" && full.isDefault)
    #expect(full.allowVolumeExpansion == true)
  }
}
