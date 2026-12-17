/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import DesignSystem
import Foundation
import KubeKit
import SidecarClient
import SwiftUI
import Testing

@testable import AppFeatures

@MainActor
@Suite struct CustomResourceDefinitionListTests {
  typealias F = CustomResourceFixtures

  @Test func hasTheColumnsOfTheElectronList() {
    let context = ResourceKitFixtures.context(session: ResourceKitFixtures.session(), page: "/crd/definitions")
    let columns = CustomResourceDefinitionsResources.columns(context)
    #expect(columns.map(\.id) == ["kind", "group", "version", "shortNames", "scope", "age"])
    #expect(columns.map(\.title) == ["Resource", "Group", "Version", "Short Names", "Scope", "Age"])
    #expect(columns.filter { $0.sortKey == nil }.map(\.id) == ["shortNames"])
    let list = CustomResourceDefinitionsResources.list
    #expect(list.tableId == "crd")
    #expect(list.title == "Custom Resources")
    #expect(list.isConfigurable)
  }

  @Test func sortsAndSearchesByTheFieldsOfTheDefinition() {
    let context = ResourceKitFixtures.context(session: ResourceKitFixtures.session(), page: "/crd/definitions")
    let columns = CustomResourceDefinitionsResources.columns(context)
    let widgets = F.widgetDefinition()
    func key(_ id: String) -> SortKey? { columns.first { $0.id == id }?.sortKey?(widgets) }
    #expect(key("kind") == .text("Widget"))
    #expect(key("group") == .text("example.com"))
    #expect(key("version") == .text("v1"))
    #expect(key("scope") == .text("Namespaced"))
    #expect(key("age") != nil)
    let texts = CustomResourceDefinitionsResources.list.searchFilters.flatMap { $0(widgets) }
    #expect(texts == ["Widget", "example.com", "v1", "Namespaced"])
  }

  @Test func ordersTheStoreByGroupThenName() {
    let routes = F.gatewayDefinition()
    let widgets = F.widgetDefinition()
    let sheep = F.sheepDefinition()
    let ordered = [widgets, routes, sheep].sorted(by: CustomResourceDefinitionsResources.order)
    #expect(ordered.map(\.name) == ["widgets.example.com", "sheep.example.org", "httproutes.gateway.networking.k8s.io"])
  }

  @Test func leavesOutTheGroupsThatAreNotSelected() {
    let session = ResourceKitFixtures.session()
    let context = ResourceKitFixtures.context(session: session, page: "/crd/definitions")
    let catalog = session.customResources
    catalog.apply([F.widgetDefinition(), F.sheepDefinition()], isLoaded: true, failedLoading: false)
    let list = CustomResourceDefinitionsResources.list
    let widgets = F.widgetDefinition()
    #expect(list.rowFilter?(context)(widgets) == true)
    catalog.toggleGroup("example.org")
    #expect(list.rowFilter?(context)(widgets) == false)
    #expect(list.rowFilter?(context)(F.sheepDefinition()) == true)
    catalog.toggleGroup("example.com")
    #expect(catalog.selectedGroups == ["example.com", "example.org"])
    #expect(CustomResourceGroupSelect.placeholder(selected: catalog.selectedGroups) == "Groups: example.com, example.org")
    catalog.toggleGroup("example.org")
    #expect(CustomResourceGroupSelect.placeholder(selected: catalog.selectedGroups) == "Group: example.com")
    catalog.clearSelectedGroups()
    #expect(list.rowFilter?(context)(F.sheepDefinition()) == true)
    #expect(CustomResourceGroupSelect.placeholder(selected: []) == "All groups")
    #expect(catalog.groups == ["example.com", "example.org"])
  }

  @Test func theDetailsShowTheConversionAndTheValidation() throws {
    let widgets = F.widgetDefinition()
    #expect(CustomResourceDefinitionDetails.conversion(of: widgets) == "")
    #expect(
      CustomResourceDefinitionDetails.validation(of: widgets)
        == """
        {
          "openAPIV3Schema": {
            "properties": {
              "spec": {
                "type": "object"
              }
            },
            "type": "object"
          }
        }
        """)
    #expect(CustomResourceDefinitionDetails.validation(of: F.sheepDefinition()) == nil)
    let converted: CustomResourceDefinition = F.decode(
      #"{"apiVersion":"apiextensions.k8s.io/v1","metadata":{"name":"x.y.z"},"spec":{"group":"y.z","names":{"kind":"X","plural":"x"},"conversion":{"strategy":"None"}}}"#
    )
    #expect(CustomResourceDefinitionDetails.conversion(of: converted) == #"{"strategy":"None"}"#)
  }

  @Test func theDefinitionKindHasDetailsAndAPage() {
    let resources = ClusterResources(
      registrations: CustomResourcesResources.registrations, notifications: nil, defaults: ResourceKitFixtures.defaults())
    #expect(resources.page(for: "/crd/definitions")?.path == "/crd/definitions")
    #expect(resources.page(for: "/crd/example.com/widgets")?.path == "/crd")
    let link = ResourceLink(resource: CustomResourceDefinition.resource, name: "widgets.example.com", namespace: nil)
    #expect(resources.kind(for: link) != nil)
    #expect(ClusterResourcePages.all.flatMap { $0 }.flatMap(\.pages).map(\.path).contains("/crd"))
  }
}

@MainActor
@Suite struct CustomResourceListTests {
  typealias F = CustomResourceFixtures

  func listed(_ catalog: CustomResourceCatalog, known: [ClusterState.KnownResource] = []) -> ListedCustomResource? {
    catalog.listed(group: "example.com", plural: "widgets", known: known)
  }

  func catalog(_ definitions: [CustomResourceDefinition] = [F.widgetDefinition()], failed: Bool = false)
    -> CustomResourceCatalog
  {
    let catalog = ResourceKitFixtures.session().customResources
    catalog.apply(definitions, isLoaded: !failed, failedLoading: failed)
    return catalog
  }

  @Test func parsesThePathOfACustomResource() {
    let route = CustomResourcesResources.route(of: "/crd/example.com/widgets")
    #expect(route?.group == "example.com")
    #expect(route?.plural == "widgets")
    #expect(CustomResourcesResources.route(of: "/crd/example.com/widgets?x=1")?.plural == "widgets")
    #expect(CustomResourcesResources.route(of: "/crd/example.com") == nil)
    #expect(CustomResourcesResources.route(of: "/pods") == nil)
  }

  @Test func listsThePrinterColumnsOfThePreferredVersionWithoutAgeAndWithoutThoseWithAPriority() throws {
    let listed = try #require(listed(catalog()))
    #expect(listed.kind == "Widget")
    #expect(listed.resource.version == "v1")
    #expect(listed.columns.map(\.name) == ["Replicas", "ready state"])
    let context = ResourceKitFixtures.context(session: ResourceKitFixtures.session(), page: "/crd/example.com/widgets")
    let columns = CustomResourcesResources.columns(of: listed, context: context)
    #expect(columns.map(\.id) == ["name", "namespace", "Replicas", "ready state", "age"])
    #expect(columns.map(\.title) == ["Name", "Namespace", "Replicas", "Ready State", "Age"])
  }

  @Test func leavesOutTheNamespaceOfAClusterWideResource() throws {
    let catalog = catalog([F.widgetDefinition(scope: "Cluster")])
    let listed = try #require(listed(catalog))
    let context = ResourceKitFixtures.context(session: ResourceKitFixtures.session(), page: "/crd/example.com/widgets")
    #expect(CustomResourcesResources.columns(of: listed, context: context).map(\.id) == ["name", "Replicas", "ready state", "age"])
    #expect(!listed.resource.isNamespaced)
  }

  @Test func sortsAndSearchesByTheTextOfTheColumns() throws {
    let listed = try #require(listed(catalog()))
    let context = ResourceKitFixtures.context(session: ResourceKitFixtures.session(), page: "/crd/example.com/widgets")
    let columns = CustomResourcesResources.columns(of: listed, context: context)
    let widget = F.widget()
    #expect(columns.first { $0.id == "Replicas" }?.sortKey?(widget) == .text("3"))
    #expect(columns.first { $0.id == "ready state" }?.sortKey?(widget) == .text("True"))
    #expect(columns.first { $0.id == "name" }?.sortKey?(widget) == .text("w1"))
    let list = CustomResourcesResources.list(listed)
    #expect(list.title == "Widget")
    #expect(list.tableId == "crd_resources_/apis/example.com/v1/widgets")
    #expect(list.searchPrompt == "Widget search ...")
    #expect(list.searchFilters.flatMap { $0(widget) }.contains("w1"))
  }

  @Test func namesTheUnservedPreferredVersionWhenTheListFails() throws {
    let served = try #require(listed(catalog()))
    #expect(CustomResourcesResources.list(served).failedToLoadMessage == "Failed to load widgets")
    // The storage version is not served, but another version is: the list reads the served one.
    let other = try #require(listed(catalog([F.widgetDefinition(unserved: true)])))
    #expect(other.resource.version == "v1beta1")
    #expect(other.unservedVersion == nil)
    let none: CustomResourceDefinition = F.decode(
      """
      {"apiVersion":"apiextensions.k8s.io/v1","metadata":{"name":"widgets.example.com"},
       "spec":{"group":"example.com","scope":"Namespaced","names":{"kind":"Widget","plural":"widgets"},
         "versions":[{"name":"v1","served":false,"storage":true}]}}
      """)
    let unserved = try #require(listed(catalog([none])))
    #expect(unserved.unservedVersion == "v1")
    #expect(
      CustomResourcesResources.list(unserved).failedToLoadMessage
        == "Failed to load widgets\nPreferred version (example.com/v1) is not served")
  }

  @Test func listsADiscoveredResourceWithTheDefaultColumnsWhenTheDefinitionsAreRefused() throws {
    let known = [
      F.known("example.com", "widgets", kind: "Widget", version: "v2"),
      F.known("example.com", "widgets", kind: "Widget", version: "v1"),
      F.known("example.com", "widgets/status", kind: "Widget", version: "v2"),
      F.known("", "pods", kind: "Pod"),
    ]
    #expect(listed(catalog(), known: known)?.resource.version == "v1")
    let refused = catalog([], failed: true)
    let listed = try #require(listed(refused, known: known))
    #expect(listed.resource.version == "v2")
    #expect(listed.columns.isEmpty)
    #expect(listed.kind == "Widget")
    #expect(listed.resource.isNamespaced)
    #expect(self.listed(refused, known: []) == nil)
  }
}

@MainActor
@Suite struct CustomResourceDetailsTests {
  typealias F = CustomResourceFixtures

  @Test func usesThePrinterColumnsOfTheVersionOfTheObject() {
    let widgets = F.widgetDefinition()
    #expect(
      CustomResourceDetails.printerColumns(of: widgets, for: F.widget(version: "v1")).map(\.name)
        == ["Replicas", "ready state", "Details"])
    #expect(CustomResourceDetails.printerColumns(of: widgets, for: F.widget(version: "v1beta1")).map(\.name) == ["Old"])
    // A version the definition does not list takes the columns of the preferred one.
    #expect(
      CustomResourceDetails.printerColumns(of: widgets, for: F.widget(version: "v7")).map(\.name)
        == ["Replicas", "ready state", "Details"])
  }

  @Test func v1beta1DefinitionsHaveOneSetOfColumns() {
    let old: CustomResourceDefinition = F.decode(
      """
      {"apiVersion":"apiextensions.k8s.io/v1beta1","metadata":{"name":"things.old.io"},
       "spec":{"group":"old.io","version":"v1","scope":"Namespaced","names":{"kind":"Thing","plural":"things"},
         "additionalPrinterColumns":[{"name":"Size","type":"string","JSONPath":".spec.size"}]}}
      """)
    let thing = CustomResource(kind: "Thing", apiVersion: "old.io/v1", metadata: KubeMetadata(name: "t"))
    #expect(CustomResourceDetails.printerColumns(of: old, for: thing).map(\.name) == ["Size"])
    #expect(CustomResourceDetails.printerColumns(of: old, for: thing).first?.jsonPath == ".spec.size")
  }

  @Test func findsTheDefinitionOfAnObjectByKindAndVersion() {
    let catalog = ResourceKitFixtures.session().customResources
    catalog.apply([F.widgetDefinition(), F.sheepDefinition()], isLoaded: true, failedLoading: false)
    #expect(catalog.definition(for: F.widget())?.name == "widgets.example.com")
    #expect(catalog.definition(for: F.widget(version: "v1beta1"))?.name == "widgets.example.com")
    #expect(catalog.definition(for: F.widget(version: "v9")) == nil)
    let other = CustomResource(kind: "Gadget", apiVersion: "example.com/v1", metadata: KubeMetadata(name: "g"))
    #expect(catalog.definition(for: other) == nil)
  }

  @Test func readsTheValuesAndTheConditionsOfAnObject() {
    let widget = F.widget(
      spec: #"{"replicas":3,"tags":["a","b"],"on":true,"cfg":{"k":"v"}}"#,
      status: #"{"conditions":[{"type":"Ready","status":"True"},{"type":"Odd"}]}"#)
    #expect(widget.value(at: ".spec.replicas") == .number(3))
    #expect(widget.text(at: ".spec.tags") == "a, b")
    #expect(widget.value(at: ".spec.on") == .bool(true))
    #expect(widget.text(at: ".spec.cfg") == #"{"k":"v"}"#)
    #expect(widget.conditions.map(\.type) == ["Ready"])
  }

  @Test func keepsTheWholeObjectWhenItIsEncodedAgain() throws {
    var widget = F.widget()
    widget = widget.completing(kind: nil, apiVersion: nil, selfLink: "/apis/example.com/v1/namespaces/default/widgets/w1")
    #expect(widget.selfLink == "/apis/example.com/v1/namespaces/default/widgets/w1")
    #expect(widget.name == "w1")
    #expect(widget.namespace == "default")
    let data = try JSONEncoder().encode(widget)
    let again = try JSONDecoder().decode(CustomResource.self, from: data)
    #expect(again.raw["spec"]?["replicas"] == .number(3))
    #expect(again.kind == "Widget")
  }

  @Test func deletesWithTheResourceOfTheDefinition() async throws {
    let transport = RecordingTransport()
    let session = ResourceKitFixtures.session(transport: transport)
    let resource = try #require(F.widgetDefinition().customResource())
    try await ResourceDelete.delete(F.widget(), resource: resource, mode: .delete, client: session.client)
    try await ResourceDelete.delete(F.widget(), resource: resource, mode: .forceFinalize, client: session.client)
    #expect(transport.paths("DELETE") == ["/apis/example.com/v1/namespaces/default/widgets/w1"])
    let patch = try #require(transport.requests.first { $0.method == "PATCH" })
    #expect(String(decoding: patch.body ?? Data(), as: UTF8.self) == #"{"metadata":{"finalizers":[]}}"#)
  }
}

@MainActor
@Suite struct CustomResourceSidebarTests {
  typealias F = CustomResourceFixtures

  @Test func splitsAKindIntoWords() {
    #expect(CustomResourceSidebar.formatKind("HTTPRoute") == "HTTP Route")
    #expect(CustomResourceSidebar.formatKind("CertificateRequest") == "Certificate Request")
    #expect(CustomResourceSidebar.formatKind("Widget") == "Widget")
    #expect(CustomResourceSidebar.formatKind("GRPCRoute") == "GRPC Route")
    #expect(CustomResourceSidebar.formatKind("TLSRoute2") == "TLS Route2")
  }

  @Test func listsAGroupForEachApiGroupWithItsResources() {
    let state = ClusterState(resourcesToShow: ["example.com/widgets", "gateway.networking.k8s.io/httproutes"])
    let catalog = ResourceKitFixtures.session().customResources
    catalog.apply(
      [F.widgetDefinition(), F.sheepDefinition(), F.gatewayDefinition()], isLoaded: true, failedLoading: false)
    let items = CustomResourceSidebar.registrations(
      entries: catalog.entries(known: []), state: state, page: "/crd/example.com/widgets", open: { _ in })
    #expect(
      items.map(\.id) == [
        "sidebar-item-custom-resource-group-example.com",
        "sidebar-item-custom-resource-group-example.com/widgets",
        "sidebar-item-custom-resource-group-example.org",
        "sidebar-item-custom-resource-group-example.org/sheep",
        "sidebar-item-custom-resource-group-gateway.networking.k8s.io",
        "sidebar-item-custom-resource-group-gateway.networking.k8s.io/httproutes",
      ])
    #expect(items.allSatisfy { $0.id.hasPrefix(CustomResourceSidebar.groupPrefix) })
    #expect(items[0].parentId == ClusterSidebarMenu.ID.customResources)
    #expect(items[0].title == "example\u{200B}.com")
    #expect(items[0].orderNumber == 1)
    #expect(items[2].orderNumber == 2)
    #expect(items[1].parentId == items[0].id)
    #expect(items[1].title == "Widget")
    #expect(items[1].orderNumber == 0)
    #expect(items[5].title == "HTTP Route")
    #expect(items[1].isActive == true)
    #expect(items[3].isActive == false)
    #expect(items[1].isVisible == true)
    #expect(items[3].isVisible == false)
    #expect(items[0].isVisible == nil)
  }

  @Test func opensThePageOfAResource() {
    let catalog = ResourceKitFixtures.session().customResources
    catalog.apply([F.widgetDefinition()], isLoaded: true, failedLoading: false)
    var opened: [String] = []
    let items = CustomResourceSidebar.registrations(
      entries: catalog.entries(known: []), state: ClusterState(), page: nil, open: { opened.append($0) })
    items[1].action()
    #expect(opened == ["/crd/example.com/widgets"])
  }

  @Test func listsTheDiscoveredResourcesWhenTheDefinitionsAreRefused() {
    let known = [
      F.known("", "pods", kind: "Pod"),
      F.known("networking.k8s.io", "ingresses", kind: "Ingress"),
      F.known("nodots", "things", kind: "Thing"),
      F.known("gateway.networking.k8s.io", "httproutes", kind: "HTTPRoute", version: "v1"),
      F.known("gateway.networking.k8s.io", "httproutes/status", kind: "HTTPRoute", version: "v1"),
      F.known("gateway.networking.k8s.io", "httproutes", kind: "HTTPRoute", version: "v1beta1"),
      F.known("gateway.networking.k8s.io", "gateways", kind: "Gateway", version: "v1"),
      F.known("example.com", "widgets", kind: "Widget"),
    ]
    let catalog = ResourceKitFixtures.session().customResources
    catalog.apply([F.widgetDefinition()], isLoaded: true, failedLoading: false)
    #expect(catalog.entries(known: known).map(\.plural) == ["widgets"])
    catalog.apply([], isLoaded: false, failedLoading: true)
    let entries = catalog.entries(known: known)
    #expect(
      entries == [
        .init(group: "example.com", plural: "widgets", kind: "Widget"),
        .init(group: "gateway.networking.k8s.io", plural: "gateways", kind: "Gateway"),
        .init(group: "gateway.networking.k8s.io", plural: "httproutes", kind: "HTTPRoute"),
      ])
  }

  @Test func readsTheDiscoveryOfTheClusterState() {
    let state = ClusterState(
      json: .object([
        "knownResources": .array([
          .object([
            "kind": "Widget", "group": "example.com", "version": "v1", "apiName": "widgets", "namespaced": .bool(true),
          ]),
          .object(["kind": "Broken"]),
        ])
      ]))
    #expect(state.knownResources == [F.known("example.com", "widgets", kind: "Widget")])
    #expect(ClusterState(json: .object([:])).knownResources.isEmpty)
  }
}

@MainActor
@Suite struct CustomResourceLinkTests {
  typealias F = CustomResourceFixtures

  func session() -> ClusterSession {
    let session = ResourceKitFixtures.session()
    session.customResources.apply(
      [F.widgetDefinition(), F.sheepDefinition()], isLoaded: true, failedLoading: false)
    return session
  }

  func resources() -> ClusterResources {
    ClusterResources(defaults: ResourceKitFixtures.defaults())
  }

  @Test func aLinkToACustomResourceHasAKindOnceItsDefinitionIsKnown() throws {
    let resources = resources()
    let link = try #require(ResourceLink("/apis/example.com/v1/namespaces/default/widgets/w1"))
    #expect(resources.kind(for: link) == nil)
    let kind = try #require(resources.kind(for: link, in: session()))
    #expect(kind.resource.group == "example.com")
    #expect(kind.resource.plural == "widgets")
    #expect(kind.resource.kind == "Widget")
    #expect(kind.resource.isNamespaced)
    #expect(kind.resource.version == "v1")
  }

  @Test func aLinkToAnotherServedVersionKeepsTheVersion() throws {
    let link = try #require(ResourceLink("/apis/example.com/v1beta1/namespaces/default/widgets/w1"))
    #expect(try #require(resources().kind(for: link, in: session())).resource.version == "v1beta1")
    let unknown = try #require(ResourceLink("/apis/example.com/v9/namespaces/default/widgets/w1"))
    #expect(try #require(resources().kind(for: unknown, in: session())).resource.version == "v1")
  }

  @Test func aLinkToAClusterWideCustomResourceHasAKind() throws {
    let link = try #require(ResourceLink("/apis/example.org/v1alpha1/sheep/dolly"))
    let kind = try #require(resources().kind(for: link, in: session()))
    #expect(!kind.resource.isNamespaced)
    #expect(kind.resource.plural == "sheep")
  }

  @Test func aLinkToAnUnknownResourceHasNoKind() throws {
    let resources = resources()
    let session = session()
    #expect(resources.kind(for: try #require(ResourceLink("/apis/example.com/v1/namespaces/a/gadgets/g")), in: session) == nil)
    #expect(resources.kind(for: try #require(ResourceLink("/apis/other.com/v1/namespaces/a/widgets/w")), in: session) == nil)
    #expect(
      resources.kind(for: try #require(ResourceLink("/api/v1/namespaces/a/widgets/w")), in: session) == nil)
  }

  @Test func aRegisteredKindWinsOverACustomResource() throws {
    let link = try #require(ResourceLink("/api/v1/namespaces/default/events/e1"))
    #expect(resources().kind(for: link, in: session())?.resource == KubeEvent.resource)
  }

  @Test func aDiscoveredResourceHasAKindWhenTheDefinitionsAreRefused() throws {
    let session = ResourceKitFixtures.session()
    session.customResources.apply([], isLoaded: false, failedLoading: true)
    let known = [F.known("example.com", "widgets", kind: "Widget")]
    let link = try #require(ResourceLink("/apis/example.com/v1/namespaces/default/widgets/w1"))
    #expect(resources().kind(for: link, in: session) == nil)
    let kind = try #require(resources().kind(for: link, in: session, known: known))
    #expect(kind.resource.kind == "Widget")
  }

  @Test func theLinkOfAReferenceUsesThePluralOfTheDefinition() throws {
    let session = session()
    let resources = resources()
    let context = ResourceKitFixtures.context(session: session, page: "/events")
    // `lowerAndPluralize("Sheep")` would guess `sheeps`.
    let link = try #require(context.link(kind: "Sheep", apiVersion: "example.org/v1alpha1", name: "dolly"))
    #expect(link.path == "/apis/example.org/v1alpha1/sheep/dolly")
    let guessed = ResourceLink.lookup(
      kind: "Sheep", apiVersion: "example.org/v1alpha1", name: "dolly", namespace: nil, parentNamespace: nil,
      resources: resources.knownResources(in: ResourceKitFixtures.session()))
    #expect(guessed?.plural == "sheeps")
    #expect(
      context.link(kind: "Widget", apiVersion: "example.com/v1", name: "w1", namespace: "ns")?.path
        == "/apis/example.com/v1/namespaces/ns/widgets/w1")
  }

  @Test func theDetailsOfAnObjectShowTheKindFromTheCatalog() throws {
    let session = session()
    let link = try #require(ResourceLink("/apis/example.com/v1/namespaces/default/widgets/w1"))
    let context = ResourceKitFixtures.context(session: session, page: "/events")
    let kind = try #require(context.resources.kind(for: link, in: session))
    _ = kind.details(link, context)
  }
}
