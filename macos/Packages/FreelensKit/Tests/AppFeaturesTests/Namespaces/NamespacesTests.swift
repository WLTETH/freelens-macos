/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import DesignSystem
import Foundation
import KubeKit
import SidecarClient
import Synchronization
import Testing

@testable import AppFeatures

@MainActor
@Suite struct NamespacesTests {
  private func context(transport: any KubeTransport = EchoTransport()) -> ResourceContext {
    ResourceKitFixtures.context(
      session: ResourceKitFixtures.session(transport: transport), page: "/namespaces",
      registrations: NamespacesResources.registrations)
  }

  private func namespace(
    _ name: String = "team", phase: String? = "Active", annotations: String = ""
  ) -> KubeNamespace {
    let status = phase.map { #","status":{"phase":"\#($0)"}"# } ?? ""
    return ConfigFixtures.object(
      #"{"apiVersion":"v1","kind":"Namespace",\#(ConfigFixtures.metadata(name, namespace: nil, extra: annotations))\#(status)}"#
    )
  }

  @Test func registersThePageAndTheKind() {
    let resources = ClusterResources(
      registrations: NamespacesResources.registrations, notifications: nil, defaults: ResourceKitFixtures.defaults())
    #expect(resources.page(for: "/namespaces") != nil)
    #expect(resources.kind(for: ResourceLink(resource: KubeNamespace.resource, name: "team", namespace: nil)) != nil)
    let sidebar = ClusterSidebarMenu.entries.first { $0.id == ClusterSidebarMenu.ID.namespaces }
    #expect(sidebar?.path == "/namespaces")
  }

  @Test func theListHasTheColumnsOfTheElectronList() {
    let columns = NamespacesResources.columns(context())
    #expect(columns.map(\.id) == ["name", "labels", "age", "status"])
    #expect(columns.map(\.title) == ["Name", "Labels", "Age", "Status"])
    #expect(columns.allSatisfy { $0.sortKey != nil })
    let list = NamespacesResources.list
    #expect(list.tableId == "namespaces")
    #expect(list.title == "Namespaces")
    #expect(list.add?.help == "Add Namespace")
    #expect(list.isConfigurable)
    #expect(list.isSelectable)
  }

  @Test func theListSortsByLabelsAsAListAndSearchesTheStatus() throws {
    let columns = NamespacesResources.columns(context())
    let labels = try #require(columns.first { $0.id == "labels" }?.sortKey)
    #expect(labels(namespace()) == .list([.text("app=web")]))
    let texts = NamespacesResources.list.searchFilters.flatMap { $0(namespace(phase: "Terminating")) }
    #expect(texts.contains("Terminating"))
    #expect(texts.contains("team"))
  }

  @Test func theStatusHasTheColorsOfTheElectronStyles() {
    #expect(NamespacesResources.tone(of: "Active") == .ok)
    #expect(NamespacesResources.tone(of: "Terminating") == .terminated)
    #expect(NamespacesResources.tone(of: "Finalizing") == .terminated)
    #expect(namespace(phase: nil).phase == "-")
  }

  @Test func aSubnamespaceNamesItsParentInAnAnnotation() {
    let sub = namespace("child", annotations: #","annotations":{"hnc.x-k8s.io/subnamespace-of":"parent"}"#)
    #expect(sub.isSubnamespace)
    #expect(NamespacesResources.parent(of: sub) == "parent")
    #expect(!namespace().isSubnamespace)
  }

  // MARK: Add

  @Test func theNameIsLowercaseAndTrimmedAndValid() {
    let model = AddNamespaceModel()
    #expect(!model.isValid)
    model.setName(" My-Team ")
    #expect(model.name == " my-team ")
    #expect(model.trimmed == "my-team")
    #expect(model.isValid)
    model.setName("not valid!")
    #expect(!model.isValid)
  }

  @Test func createsTheNamespaceWithOnlyItsName() async throws {
    let transport = EchoTransport()
    let model = AddNamespaceModel()
    model.setName("team-a")
    #expect(await model.create(context: context(transport: transport)))
    let request = try #require(transport.requests.first { $0.method == "POST" })
    #expect(request.path.hasSuffix("/api/v1/namespaces"))
    let body = try JSONValue.parse(try #require(request.body))
    #expect(body["metadata"]?["name"] == "team-a")
    #expect(body["kind"] == "Namespace")
  }

  @Test func doesNotCreateWithAnInvalidName() async {
    let transport = EchoTransport()
    let model = AddNamespaceModel()
    model.setName("Bad Name")
    #expect(await model.create(context: context(transport: transport)) == false)
    #expect(transport.requests.isEmpty)
  }

  @Test func showsTheErrorWhenTheCreateFails() async {
    let store = NotificationStore()
    let session = ResourceKitFixtures.session(transport: EchoTransport(failure: "already exists"))
    let resources = ClusterResources(
      registrations: NamespacesResources.registrations, notifications: store, defaults: ResourceKitFixtures.defaults())
    let context = ResourceContext(
      clusterId: "c1", page: "/namespaces", session: session, frame: ClusterFrameModel(defaults: ResourceKitFixtures.defaults()),
      resources: resources, navigate: { _ in })
    let model = AddNamespaceModel()
    model.setName("team")
    #expect(await model.create(context: context) == false)
    #expect(store.notifications.map(\.status) == [.error])
  }

  // MARK: Delete

  @Test func deletingANamespaceDropsItFromTheSelection() async throws {
    let transport = EchoTransport()
    let context = context(transport: transport)
    let selection = context.session.selection
    selection.selectSingle("team")
    try await NamespacesResources.remove(namespace(), session: context.session)
    #expect(transport.requests.contains { $0.method == "DELETE" && $0.path.contains("/api/v1/namespaces/team") })
    #expect(selection.selectedNamespaces.isEmpty)
  }

  @Test func deletingASubnamespaceDeletesItsAnchorFirstAtTheVersionOfItsDefinition() async throws {
    let transport = AnchorTransport(definition: Self.anchorDefinition)
    let session = ResourceKitFixtures.session(transport: transport)
    let sub = namespace("child", annotations: #","annotations":{"hnc.x-k8s.io/subnamespace-of":"parent"}"#)
    try await NamespacesResources.remove(sub, session: session)
    let deletes = transport.requests.filter { $0.method == "DELETE" }.map(\.path)
    #expect(deletes.count == 2)
    #expect(deletes[0].contains("/apis/hnc.x-k8s.io/v1alpha3/namespaces/parent/subnamespaceanchors/child"))
    #expect(deletes[1].contains("/api/v1/namespaces/child"))
  }

  @Test func aSubnamespaceWithoutTheDefinitionIsDeletedAlone() async throws {
    let transport = AnchorTransport(definition: nil)
    let session = ResourceKitFixtures.session(transport: transport)
    let sub = namespace("child", annotations: #","annotations":{"hnc.x-k8s.io/subnamespace-of":"parent"}"#)
    try await NamespacesResources.remove(sub, session: session)
    #expect(transport.requests.filter { $0.method == "DELETE" }.count == 1)
  }

  static let anchorDefinition = """
    {"apiVersion":"apiextensions.k8s.io/v1","kind":"CustomResourceDefinition",\
    "metadata":{"name":"subnamespaceanchors.hnc.x-k8s.io","uid":"u"},\
    "spec":{"group":"hnc.x-k8s.io","scope":"Namespaced","names":{"kind":"SubnamespaceAnchor","plural":"subnamespaceanchors"},\
    "versions":[{"name":"v1alpha2","served":true,"storage":false},{"name":"v1alpha3","served":true,"storage":true}]}}
    """

  @Test func theSelectionKeepsWhatItHadWhenNothingWasPicked() {
    let selection = NamespaceSelection(clusterId: "c9", defaults: ResourceKitFixtures.defaults())
    selection.allowedNamespaces = ["default", "team"]
    selection.clearSelected(["default"])
    #expect(selection.selectedNamespaces == ["default"])
    selection.selectSingle("team")
    selection.toggleSingle("default")
    selection.clearSelected(["team"])
    #expect(selection.selectedNamespaces == ["default"])
  }

  @Test func aClusterLimitedToNamespacesListsThemWithoutAskingTheCluster() async throws {
    let transport = RecordingTransport()
    let session = ResourceKitFixtures.session(transport: transport, namespaces: ["dev", "ops"])
    let items = try #require(NamespacesResources.accessibleNamespaces(of: session))
    #expect(items.map(\.name) == ["dev", "ops"])
    #expect(Set(items.map(\.id)).count == 2)
    #expect(items[0].selfLink == "/api/v1/namespaces/dev")
    let model = ResourceListModel<KubeNamespace>()
    let task = Task { await model.run(store: session.namespaces, session: session, staticItems: items) }
    await waitUntil { model.isLoaded }
    #expect(model.rows.map(\.object.name) == ["dev", "ops"])
    task.cancel()
    #expect(transport.requests.isEmpty)
    session.selection.accessibleNamespaces = []
    #expect(NamespacesResources.accessibleNamespaces(of: session) == nil)
  }
}

/// Answers the CRD of the anchors, or a 404 without one, and records the requests.
private final class AnchorTransport: KubeTransport {
  private let recorded = Mutex<[KubeRequest]>([])
  private let definition: String?

  init(definition: String?) { self.definition = definition }

  var requests: [KubeRequest] { recorded.withLock { $0 } }

  func send(_ request: KubeRequest) async throws -> KubeResponse {
    recorded.withLock { $0.append(request) }
    let version = #"{"groupVersion":"apiextensions.k8s.io/v1","version":"v1"}"#
    if request.path.hasSuffix("/apis/apiextensions.k8s.io") {
      return KubeResponse(
        status: 200, body: Data(#"{"preferredVersion":\#(version),"versions":[\#(version)]}"#.utf8))
    }
    if request.path.hasSuffix("/apis/apiextensions.k8s.io/v1") {
      return KubeResponse(status: 200, body: Data(#"{"resources":[{"name":"customresourcedefinitions"}]}"#.utf8))
    }
    if request.method == "GET", request.path.contains("customresourcedefinitions/subnamespaceanchors") {
      if let definition { return KubeResponse(status: 200, body: Data(definition.utf8)) }
      return KubeResponse(status: 404, body: Data(#"{"kind":"Status","code":404,"message":"not found"}"#.utf8))
    }
    return KubeResponse(status: 200, body: Data(#"{"metadata":{}}"#.utf8))
  }

  func stream(_ request: KubeRequest) async throws -> KubeStreamResponse {
    let (lines, _) = AsyncThrowingStream<Data, Error>.makeStream()
    return KubeStreamResponse(status: 200, lines: lines)
  }
}
