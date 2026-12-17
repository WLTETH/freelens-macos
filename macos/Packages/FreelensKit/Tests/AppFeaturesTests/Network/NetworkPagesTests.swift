/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import DesignSystem
import Foundation
import KubeKit
import Testing

@testable import AppFeatures

@MainActor
@Suite struct NetworkPagesTests {
  @Test func registersAPageForEveryNetworkItemOfTheSidebarExceptPortForwarding() {
    let resources = ClusterResources(
      registrations: NetworkResources.registrations, notifications: nil, defaults: ResourceKitFixtures.defaults())
    for path in ["/services", "/endpoints", "/endpoint-slices", "/ingresses", "/ingress-classes", "/network-policies"]
    {
      #expect(resources.page(for: path) != nil, "no page at \(path)")
    }
    let sidebar = ClusterSidebarMenu.entries.filter { $0.parentId == ClusterSidebarMenu.ID.network }.compactMap(\.path)
    let registered = Set(NetworkResources.registrations.flatMap(\.pages).map(\.path))
    #expect(Set(sidebar).subtracting(registered) == ["/port-forwards"])
    #expect(registered.subtracting(sidebar).isEmpty)
  }

  @Test func theClusterListsThePagesAndRegistersTheKindsForTheDetailsPanel() {
    #expect(
      ClusterResourcePages.all.flatMap { $0 }.flatMap(\.pages).map(\.path).contains("/network-policies"))
    let resources = ClusterResources(
      registrations: NetworkResources.registrations, notifications: nil, defaults: ResourceKitFixtures.defaults())
    for resource in [
      Service.resource, Endpoints.resource, EndpointSlice.resource, Ingress.resource, IngressClass.resource,
      NetworkPolicy.resource,
    ] {
      let link = ResourceLink(resource: resource, name: "x", namespace: "default")
      #expect(resources.kind(for: link) != nil, "no kind for \(resource.plural)")
    }
  }

  @Test func ingressesAndClassesAskForTheOldApiOnOldClusters() {
    #expect(IngressesResources.kind.resource.plural == "ingresses")
    #expect(Ingress.versionOptions.fallbackApiBases == ["/apis/extensions/v1beta1/ingresses"])
  }
}

@MainActor
@Suite struct ServiceTests {
  @Test func hasTheColumnsOfTheElectronList() throws {
    let columns = ServicesResources.columns(NetworkFixtures.context())
    #expect(columns.map(\.id) == ["name", "namespace", "type", "cluster-ip", "external-ip", "port", "age", "status"])
    #expect(
      columns.map(\.title) == ["Name", "Namespace", "Type", "Cluster IP", "External IP", "Ports", "Age", "Status"])
    #expect(columns.first { $0.id == "external-ip" }?.sortKey == nil)
    #expect(columns.filter { $0.sortKey == nil }.map(\.id) == ["external-ip"])
    let list = ServicesResources.list
    #expect(list.tableId == "network_services")
    #expect(list.title == "Services")
    #expect(list.isConfigurable)
  }

  @Test func searchesTheLabelsTheSelectorAndThePorts() {
    let service = NetworkFixtures.service()
    let texts = ServicesResources.list.searchFilters.flatMap { $0(service) }
    #expect(texts.contains("app=web"))
    #expect(texts.contains("app=web"))
    #expect(texts.contains("80:8080/TCP 443:8443/TCP"))
  }

  @Test func sortsByTheFirstPortTheClusterIpTheTypeAndTheStatus() throws {
    let service = NetworkFixtures.service()
    let columns = ServicesResources.columns(NetworkFixtures.context())
    #expect(NetworkFixtures.key(columns, "port", service) == .number(80))
    #expect(NetworkFixtures.key(columns, "cluster-ip", service) == .text("10.0.0.7"))
    #expect(NetworkFixtures.key(columns, "type", service) == .text("ClusterIP"))
    #expect(NetworkFixtures.key(columns, "status", service) == .text("Active"))
    let none = NetworkFixtures.service("x", spec: #""spec":{"clusterIP":"None"}"#)
    #expect(NetworkFixtures.key(columns, "port", none) == .some(.none))
    #expect(none.type == "-")
  }

  @Test func showsTheLoadBalancerAddressesThenTheExternalNameThenADash() {
    let balancer = NetworkFixtures.service(
      "lb", spec: #""spec":{"type":"LoadBalancer","externalIPs":["9.9.9.9"]}"#,
      status: #""status":{"loadBalancer":{"ingress":[{"ip":"1.1.1.1"},{"hostname":"lb.example.com"}]}}"#)
    #expect(ServiceLogic.externalIPsText(balancer) == "1.1.1.1, lb.example.com")
    let external = NetworkFixtures.service("ext", spec: #""spec":{"type":"ExternalName","externalName":"db.example.com"}"#)
    #expect(ServiceLogic.externalIPsText(external) == "db.example.com")
    #expect(ServiceLogic.detailAddresses(external) == ["db.example.com"])
    #expect(ServiceLogic.externalIPsText(NetworkFixtures.service()) == "-")
    let fixed = NetworkFixtures.service("fx", spec: #""spec":{"externalIPs":["8.8.8.8"]}"#)
    #expect(ServiceLogic.externalIPsText(fixed) == "8.8.8.8")
  }

  @Test func aLoadBalancerWithoutAnAddressIsPending() {
    let pending = NetworkFixtures.service("lb", spec: #""spec":{"type":"LoadBalancer"}"#)
    #expect(pending.statusText == "Pending")
    #expect(ServiceLogic.statusTone(pending) == .warning)
    #expect(ServiceLogic.statusTone(NetworkFixtures.service()) == .ok)
  }

  @Test func writesAPortAsTheDetailsDo() {
    let service = NetworkFixtures.service(
      spec:
        #""spec":{"ports":[{"name":"http","protocol":"TCP","appProtocol":"h2c","port":80,"targetPort":"web","nodePort":30080},{"port":53,"protocol":"UDP"}]}"#
    )
    #expect(ServiceLogic.portText(service.ports[0]) == "http: 30080 → 80/h2c → web/TCP")
    #expect(ServiceLogic.portText(service.ports[1]) == "53 → 53/UDP")
  }

  @Test func linksExternalAddressesByTheirPorts() {
    #expect(ServiceLogic.externalProtocol(NetworkFixtures.service()) == "https")
    let http = NetworkFixtures.service("h", spec: #""spec":{"ports":[{"port":80}]}"#)
    #expect(ServiceLogic.externalProtocol(http) == "http")
    let other = NetworkFixtures.service("o", spec: #""spec":{"ports":[{"port":22}]}"#)
    #expect(ServiceLogic.externalProtocol(other) == nil)
  }

  @Test func findsTheSlicesTheServiceOwns() {
    let service = NetworkFixtures.service()
    let own = NetworkFixtures.slice("a")
    let other = NetworkFixtures.slice("b", owner: "api")
    var elsewhere = NetworkFixtures.slice("c")
    elsewhere.metadata.namespace = "kube-system"
    #expect(ServiceLogic.endpointSlices(of: service, in: [own, other, elsewhere]).map(\.name) == ["a"])
  }

  @Test func decodesTheFieldsOnlyTheDetailsShow() {
    let service = NetworkFixtures.service(
      "lb",
      spec:
        #""spec":{"type":"LoadBalancer","sessionAffinity":"ClientIP","sessionAffinityConfig":{"clientIP":{"timeoutSeconds":600}},"topologyKeys":["zone"]}"#,
      status:
        #""status":{"loadBalancer":{"ingress":[{"ip":"1.1.1.1","ipMode":"VIP","ports":[{"port":80,"protocol":"TCP","error":"boom"}]}],"conditions":[{"type":"Ready","status":"True","reason":"Ok","lastTransitionTime":"2026-01-01T00:00:00Z"}]}}"#
    )
    #expect(service.spec?.sessionAffinityConfig?.clientIP?.timeoutSeconds == 600)
    #expect(service.spec?.topologyKeys == ["zone"])
    #expect(service.status?.loadBalancer?.ingress?.first?.ports?.first?.error == "boom")
    #expect(service.status?.loadBalancer?.conditions?.first?.reason == "Ok")
  }

  @Test func theMenuIsEditAndDeleteAndTheForwardSlotIsSetByThePortForwardDialog() {
    let context = NetworkFixtures.context()
    let service = NetworkFixtures.service()
    #expect(ServicesResources.kind.menu(for: service, context: context).map(\.id) == ["delete-kube-object-delete"])
    #expect(context.actions.portForward != nil)
    var forwarded: (ResourceObjectRef, Int?)?
    context.actions.portForward = { forwarded = ($0, $1) }
    context.actions.portForward?(ResourceObjectRef(service, clusterId: context.clusterId), 80)
    #expect(forwarded?.0.kind == "Service")
    #expect(forwarded?.0.selfLink == "/api/v1/namespaces/default/services/web")
    #expect(forwarded?.1 == 80)
  }

  @Test func editShowsOnceTheDockSetsIt() {
    let context = NetworkFixtures.context()
    context.actions.edit = { _ in }
    let ids = ServicesResources.kind.menu(for: NetworkFixtures.service(), context: context).map(\.id)
    #expect(ids == ["edit-kube-object", "delete-kube-object-delete"])
  }
}

@MainActor
@Suite struct EndpointsTests {
  @Test func hasTheColumnsOfTheElectronList() {
    let columns = EndpointsResources.columns(NetworkFixtures.context())
    #expect(columns.map(\.id) == ["name", "namespace", "endpoints", "age"])
    #expect(columns.map(\.title) == ["Name", "Namespace", "Endpoints", "Age"])
    #expect(columns.first { $0.id == "endpoints" }?.sortKey == nil)
    #expect(EndpointsResources.list.tableId == "network_endpoints")
  }

  @Test func listsEveryAddressWithEveryPortAndBracketsIPv6() {
    #expect(NetworkFixtures.endpoints().summary == "10.1.0.4:8080, [fd00::4]:8080, 10.1.0.6:9090")
  }

  @Test func showsNoneWithoutSubsets() {
    var empty = NetworkFixtures.endpoints()
    empty.subsets = nil
    #expect(empty.summary == "<none>")
    #expect(EndpointSubsetRows.subsets(of: empty).isEmpty)
  }

  @Test func givesEverySubsetItsListsEvenWhenTheClusterOmitsThem() {
    let rows = EndpointSubsetRows.subsets(of: NetworkFixtures.endpoints())
    #expect(rows.count == 2)
    #expect(rows[0].addresses.map(\.ip) == ["10.1.0.4", "fd00::4"])
    #expect(rows[0].notReadyAddresses.map(\.ip) == ["10.1.0.5"])
    #expect(rows[1].notReadyAddresses.isEmpty)
    #expect(rows[1].ports.map(\.port) == [9090])
  }

  @Test func linksTheTargetOfAnAddress() throws {
    let context = NetworkFixtures.context()
    let endpoints = NetworkFixtures.endpoints()
    let target = try #require(endpoints.subsets?.first?.addresses?.first?.targetRef)
    let link = NetworkText.link(of: target, parentNamespace: endpoints.namespace, context: context)
    #expect(link?.path == "/api/v1/namespaces/default/pods/web-0")
  }
}

@MainActor
@Suite struct EndpointSliceTests {
  @Test func hasTheColumnsOfTheElectronList() throws {
    let columns = EndpointSlicesResources.columns(NetworkFixtures.context())
    #expect(columns.map(\.id) == ["name", "namespace", "addressType", "ports", "endpoints", "age"])
    #expect(columns.map(\.title) == ["Name", "Namespace", "Address Type", "Ports", "Endpoints", "Age"])
    #expect(columns.allSatisfy { $0.sortKey != nil })
    #expect(EndpointSlicesResources.list.tableId == "network_endpoint_slices")
    let slice = NetworkFixtures.slice()
    #expect(NetworkFixtures.key(columns, "ports", slice) == .text("8080/TCP, 53/UDP"))
    #expect(
      NetworkFixtures.key(columns, "endpoints", slice) == .text("10.1.0.4, 10.1.0.5, 10.1.0.6"))
  }

  @Test func listsOneRowPerAddress() {
    let rows = EndpointSliceDetailsSection.addresses(of: NetworkFixtures.slice())
    #expect(rows.map(\.address) == ["10.1.0.4", "10.1.0.5", "10.1.0.6"])
    #expect(rows[0].endpoint.nodeName == "node-a")
    #expect(rows[2].endpoint.hostname == nil)
  }

  @Test func showsOnlyTheConditionsThatAreTrue() {
    let slice = NetworkFixtures.slice()
    let endpoints = slice.endpoints ?? []
    #expect(EndpointSliceDetailsSection.conditions(of: endpoints[0]) == ["Ready", "Serving"])
    #expect(EndpointSliceDetailsSection.conditions(of: endpoints[1]) == ["Terminating"])
    #expect(EndpointSliceDetailsSection.tone(ofCondition: "Ready") == .ok)
    #expect(EndpointSliceDetailsSection.tone(ofCondition: "Serving") == .info)
    #expect(EndpointSliceDetailsSection.tone(ofCondition: "Terminating") == .terminated)
  }

  @Test func linksTheNodeAndTheTarget() throws {
    let context = NetworkFixtures.context()
    let slice = NetworkFixtures.slice()
    let endpoint = try #require(slice.endpoints?.first)
    #expect(context.link(kind: "Node", apiVersion: nil, name: endpoint.nodeName)?.path == "/api/v1/nodes/node-a")
    let target = try #require(endpoint.targetRef)
    #expect(
      NetworkText.link(of: target, parentNamespace: slice.namespace, context: context)?.path
        == "/api/v1/namespaces/default/pods/web-0")
  }
}

@MainActor
@Suite struct IngressTests {
  @Test func hasTheColumnsOfTheElectronList() throws {
    let columns = IngressesResources.columns(NetworkFixtures.context())
    #expect(columns.map(\.id) == ["name", "namespace", "ingress-class", "load-balancers", "rules", "age"])
    #expect(columns.map(\.title) == ["Name", "Namespace", "Class", "LoadBalancers", "Rules", "Age"])
    #expect(columns.filter { $0.sortKey == nil }.map(\.id) == ["load-balancers", "rules"])
    #expect(IngressesResources.list.tableId == "network_ingresses")
    #expect(NetworkFixtures.key(columns, "ingress-class", NetworkFixtures.ingress()) == .text("nginx"))
  }

  @Test func searchesThePortsAndTheClass() {
    let texts = IngressesResources.list.searchFilters.flatMap { $0(NetworkFixtures.ingress()) }
    #expect(texts.contains("80, 443"))
    #expect(texts.contains("nginx"))
  }

  @Test func takesTheClassFromTheLegacyAnnotationWhenTheSpecHasNone() {
    let ingress: Ingress = NetworkFixtures.object(
      #"{"apiVersion":"networking.k8s.io/v1","kind":"Ingress",\#(NetworkFixtures.metadata("old", extra: #","annotations":{"kubernetes.io/ingress.class":"traefik"}"#)),"spec":{}}"#
    )
    #expect(ingress.ingressClassName == "traefik")
    #expect(ingress.spec?.ingressClassName == nil)
  }

  @Test func foldsTheLoadBalancersAndRoutesAfterTheFirst() {
    let ingress = NetworkFixtures.ingress()
    #expect(IngressLogic.loadBalancersText(ingress.loadBalancers, max: 1) == "1.2.3.4 +2")
    #expect(IngressLogic.loadBalancersText(ingress.loadBalancers, max: 20) == "1.2.3.4, lb.example.com, 5.6.7.8")
    #expect(IngressLogic.loadBalancersText([], max: 1) == "")
    let routes = IngressLogic.routes(of: ingress)
    #expect(routes.count == 3)
    #expect(IngressLogic.routeLines(routes, max: 1) == ["https://a.example.com/ ⇢ web:80", "2 more..."])
    #expect(
      IngressLogic.routeLines(routes, max: 20)
        == ["https://a.example.com/ ⇢ web:80", "https://a.example.com/api ⇢ api:http", "https://*.example.com/ ⇢ wild:80"])
  }

  @Test func linksOnlyHostsWithoutAWildcard() {
    let ingress = NetworkFixtures.ingress()
    let routes = IngressLogic.routes(of: ingress)
    #expect(routes.map(\.displayAsLink) == [true, true, false])
    let perRule = ingress.rules.map { IngressLogic.routes(of: ingress, rule: $0).count }
    #expect(perRule == [2, 1])
    #expect(routes.map(\.pathname) == ["/", "/api", "/"])
    #expect(routes.map(\.url).first == ingress.routeDeclarations.first?.url)
  }

  @Test func usesHttpWithoutTlsAndUnknownWithoutABackend() {
    let ingress = NetworkFixtures.ingress(
      "plain", spec: #""spec":{"rules":[{"host":"h.example.com","http":{"paths":[{"path":"/x"}]}}]}"#)
    let routes = IngressLogic.routes(of: ingress)
    #expect(routes.map(\.url) == ["http://h.example.com/x"])
    #expect(routes.map(\.service) == ["<unknown>"])
    #expect(ingress.ports == "80")
  }

  @Test func theBackendOfAnIngressWithoutRulesIsItsService() {
    let ingress = NetworkFixtures.ingress(
      "def", spec: #""spec":{"defaultBackend":{"service":{"name":"web","port":{"number":8080}}}}"#)
    #expect(ingress.serviceNamePort?.serviceName == "web")
    #expect(ingress.ports == "8080")
  }

  @Test func theMenuIsEditAndDelete() {
    let context = NetworkFixtures.context()
    #expect(
      IngressesResources.kind.menu(for: NetworkFixtures.ingress(), context: context).map(\.id)
        == ["delete-kube-object-delete"])
  }
}

@MainActor
@Suite struct IngressClassTests {
  @Test func hasTheColumnsOfTheElectronList() {
    let columns = IngressClassesResources.columns(NetworkFixtures.context())
    #expect(columns.map(\.id) == ["name", "controller", "apiGroup", "scope", "kind", "age"])
    #expect(columns.map(\.title) == ["Name", "Controller", "API Group", "Scope", "Kind", "Age"])
    #expect(columns.allSatisfy { $0.sortKey != nil })
    #expect(IngressClassesResources.list.tableId == "network_ingress_classess")
    #expect(IngressClassesResources.list.title == "Ingress Classes")
  }

  @Test func sortsTheNameColumnByTheNameOfTheClass() throws {
    let columns = IngressClassesResources.columns(NetworkFixtures.context())
    #expect(NetworkFixtures.key(columns, "name", NetworkFixtures.ingressClass("nginx")) == .text("nginx"))
    #expect(NetworkFixtures.key(columns, "scope", NetworkFixtures.ingressClass()) == .text("Namespace"))
    #expect(
      NetworkFixtures.key(columns, "scope", NetworkFixtures.ingressClass(parameters: false)) == .some(.none))
  }

  @Test func searchesTheControllerAndTheParameters() {
    let texts = IngressClassesResources.list.searchFilters.flatMap { $0(NetworkFixtures.ingressClass()) }
    for text in ["example.com/ingress-controller", "k8s.example.net", "Namespace", "IngressParameter"] {
      #expect(texts.contains(text))
    }
  }

  @Test func marksTheDefaultClass() {
    #expect(NetworkFixtures.ingressClass(isDefault: true).isDefault)
    #expect(!NetworkFixtures.ingressClass().isDefault)
  }

  @Test func theMenuOffersSetAsDefaultBeforeDelete() {
    let context = NetworkFixtures.context()
    let ids = IngressClassesResources.kind.menu(for: NetworkFixtures.ingressClass(), context: context).map(\.id)
    #expect(ids == ["ingress-class-set-default", "delete-kube-object-delete"])
  }

  @Test func setAsDefaultClearsTheOthersThenMarksTheClassWithOnlyTheAnnotation() async throws {
    let transport = NetworkingTransport()
    let client = NetworkFixtures.context(transport: transport).session.client
    let current = NetworkFixtures.ingressClass("b")
    let items = [
      NetworkFixtures.ingressClass("a", isDefault: true), current, NetworkFixtures.ingressClass("c"),
    ]
    try await IngressClassActions.setDefault(current, among: items, client: client)
    let patches = transport.requests.filter { $0.method == "PATCH" }
    #expect(patches.map(\.path).count == 2)
    #expect(patches[0].path.hasSuffix("/ingressclasses/a"))
    #expect(patches[1].path.hasSuffix("/ingressclasses/b"))
    #expect(patches.allSatisfy { $0.headers["Content-Type"] == "application/strategic-merge-patch+json" })
    let first = try #require(patches[0].body.flatMap { String(data: $0, encoding: .utf8) })
    #expect(first == #"{"metadata":{"annotations":{"ingressclass.kubernetes.io\/is-default-class":"false"}}}"#)
    let second = try #require(patches[1].body.flatMap { String(data: $0, encoding: .utf8) })
    #expect(second == #"{"metadata":{"annotations":{"ingressclass.kubernetes.io\/is-default-class":"true"}}}"#)
  }

  @Test func theDefaultStaysWhenTheClassIsTheDefaultAlready() async throws {
    let transport = NetworkingTransport()
    let client = NetworkFixtures.context(transport: transport).session.client
    let current = NetworkFixtures.ingressClass("a", isDefault: true)
    try await IngressClassActions.setDefault(current, among: [current], client: client)
    #expect(transport.requests.filter { $0.method == "PATCH" }.count == 1)
  }
}

@MainActor
@Suite struct NetworkPolicyTests {
  @Test func hasTheColumnsOfTheElectronList() {
    let columns = NetworkPoliciesResources.columns(NetworkFixtures.context())
    #expect(columns.map(\.id) == ["name", "namespace", "types", "age"])
    #expect(columns.map(\.title) == ["Name", "Namespace", "Policy Types", "Age"])
    #expect(columns.first { $0.id == "types" }?.sortKey == nil)
    #expect(NetworkPoliciesResources.list.tableId == "network_policies")
    #expect(NetworkPoliciesResources.list.title == "Network Policies")
  }

  @Test func readsTheLabelsAndTheTypes() {
    let policy = NetworkFixtures.policy()
    #expect(policy.matchLabels == ["app:web", "tier:fe"])
    #expect(policy.types == ["Ingress", "Egress"])
  }

  @Test func writesPortsAsProtocolAndPort() throws {
    let ports = try #require(NetworkFixtures.policy().spec?.ingress?.first?.ports)
    #expect(ports.map(NetworkPolicyLogic.portText) == ["UDP:53", "TCP:8000:8100", "TCP:<all>"])
  }

  @Test func writesAnIpBlockWithItsExceptions() throws {
    let peers = try #require(NetworkFixtures.policy().spec?.ingress?.first?.from)
    #expect(NetworkPolicyLogic.ipBlockText(peers[0].ipBlock) == "cidr: 10.0.0.0/8, except: 10.1.0.0/16")
    #expect(NetworkPolicyLogic.ipBlockText(peers[1].ipBlock) == nil)
  }

  @Test func writesSelectorsAsLines() throws {
    let policy = NetworkFixtures.policy()
    let peers = try #require(policy.spec?.ingress?.first?.from)
    #expect(NetworkPolicyLogic.selectorLines(try #require(peers[1].namespaceSelector)) == ["team: a"])
    #expect(NetworkPolicyLogic.selectorLines(try #require(peers[1].podSelector)) == ["(empty)"])
    let expressions = try #require(policy.spec?.egress?.first?.to?.first?.podSelector)
    #expect(
      NetworkPolicyLogic.selectorLines(expressions)
        == ["env (In)", "    prod", "    stage", "debug (DoesNotExist)"])
  }

  @Test func saysSoWhenThePolicyMatchesEveryPod() {
    #expect(NetworkPolicyLogic.emptyPodSelector.hasPrefix("(empty)"))
    let policy: NetworkPolicy = NetworkFixtures.object(
      #"{"kind":"NetworkPolicy",\#(NetworkFixtures.metadata("all")),"spec":{"podSelector":{}}}"#)
    #expect(policy.matchLabels.isEmpty)
  }
}
