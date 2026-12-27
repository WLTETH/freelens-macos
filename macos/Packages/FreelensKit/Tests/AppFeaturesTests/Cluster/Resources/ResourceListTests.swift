/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import DesignSystem
import Foundation
import KubeKit
import SidecarClient
import Testing

@testable import AppFeatures

@MainActor
@Suite struct ResourceTableSettingsTests {
  @Test func storesTheSortPerClusterAndTable() {
    let defaults = ResourceKitFixtures.defaults()
    let settings = ResourceTableSettings(defaults: defaults)
    let fallback = ListSortParams(sortBy: "age", orderBy: .asc)
    #expect(settings.sort(clusterId: "c1", tableId: "events", default: fallback) == fallback)
    settings.setSort(ListSortParams(sortBy: "count", orderBy: .desc), clusterId: "c1", tableId: "events")
    #expect(settings.sort(clusterId: "c1", tableId: "events", default: fallback).sortBy == "count")
    #expect(settings.sort(clusterId: "c2", tableId: "events", default: fallback) == fallback)
    #expect(settings.sort(clusterId: "c1", tableId: "pods", default: fallback) == fallback)
    // A new instance reads what the first one stored.
    let reloaded = ResourceTableSettings(defaults: defaults)
    #expect(
      reloaded.sort(clusterId: "c1", tableId: "events", default: fallback)
        == ListSortParams(sortBy: "count", orderBy: .desc))
  }

  @Test func mergesAStoredSortOverTheDefault() {
    let settings = ResourceTableSettings(defaults: ResourceKitFixtures.defaults())
    settings.setSort(ListSortParams(sortBy: "count"), clusterId: "c1", tableId: "events")
    #expect(
      settings.sort(clusterId: "c1", tableId: "events", default: ListSortParams(sortBy: "age", orderBy: .desc))
        == ListSortParams(sortBy: "count", orderBy: .desc))
  }

  @Test func keysTheSearchByNamespacesAndPromptUnlessLinked() {
    let one = ResourceSearches.key(clusterId: "c1", namespaces: ["b", "a"], prompt: "Search Pods...", isLinked: false)
    #expect(one == "c1|a,b:Search Pods...")
    #expect(
      ResourceSearches.key(clusterId: "c1", namespaces: [], prompt: "", isLinked: false) == "c1|all-namespaces:default")
    #expect(
      ResourceSearches.key(clusterId: "c1", namespaces: ["a"], prompt: "Search Pods...", isLinked: true)
        == "c1|global:linked")
    let searches = ResourceSearches()
    searches.set("nginx", for: one)
    #expect(searches.value(for: one) == "nginx")
    #expect(searches.value(for: "other").isEmpty)
  }

  @Test func readsAndWritesTheLinkedSearchPreference() {
    let resources = ClusterResources(defaults: ResourceKitFixtures.defaults())
    resources.userStore.setState(["preferences": ["persistentSearch": true]])
    #expect(resources.isSearchLinked)
    resources.setSearchLinked(false)
    #expect(!resources.isSearchLinked)
    #expect(resources.userStore.state?["preferences"]?["persistentSearch"] == false)
  }
}

@MainActor
@Suite struct ResourceListModelTests {
  @Test func showsTheObjectsOfTheSelectedNamespacesAndTheLoadState() {
    let model = ResourceListModel<KubeEvent>()
    #expect(model.state == .loading)
    let events = [
      ResourceKitFixtures.event(name: "a", namespace: "default", involved: ("Pod", "p", "u")),
      ResourceKitFixtures.event(name: "b", namespace: "kube-system", involved: ("Pod", "p", "u")),
    ]
    model.apply(
      items: events, isLoaded: true, failedLoading: false,
      filter: NamespaceFilter(allNamespaces: ["default", "kube-system"], selectedNamespaces: ["default"]))
    #expect(model.rows.map(\.object.name) == ["a"])
    #expect(model.state == .loaded)
    model.apply(items: events, isLoaded: false, failedLoading: true, filter: NamespaceFilter())
    #expect(model.state == .failed())
  }

  @Test func deletesWithTheRequestOfEachMode() async throws {
    let transport = RecordingTransport()
    let client = KubeClient(transport: transport)
    let event = ResourceKitFixtures.event(name: "e1", involved: ("Pod", "p", "u"))
    for mode in DeleteMode.allCases {
      try await ResourceDelete.delete(event, resource: KubeEvent.resource, mode: mode, client: client)
    }
    let requests = transport.requests
    #expect(requests.map(\.method) == ["DELETE", "DELETE", "PATCH"])
    #expect(requests.allSatisfy { $0.path.hasPrefix("/api-kube/api/v1/namespaces/default/events/e1") })
    #expect(requests[0].body == nil)
    let force = try #require(requests[1].body.map { String(decoding: $0, as: UTF8.self) })
    #expect(force.contains(#""gracePeriodSeconds":0"#))
    #expect(force.contains(#""propagationPolicy":"Background""#))
    #expect(requests[2].body == Data(#"{"metadata":{"finalizers":[]}}"#.utf8))
    #expect(requests[2].headers["Content-Type"] == "application/merge-patch+json")
  }

  @Test func theMenuOffersEditOnlyOnceTheEditorIsThere() {
    let session = ResourceKitFixtures.session()
    let context = ResourceKitFixtures.context(session: session)
    let event = ResourceKitFixtures.event(name: "e1", involved: ("Pod", "p", "u"))
    let kind = EventsResources.kind
    #expect(kind.menu(for: event, context: context).map(\.id) == ["delete-kube-object-delete"])
    var edited: ResourceObjectRef?
    context.actions.edit = { edited = $0 }
    let items = kind.menu(for: event, context: context)
    #expect(items.map(\.id) == ["edit-kube-object", "delete-kube-object-delete"])
    session.detailsLink = "/api/v1/namespaces/default/events/e1"
    items[0].action()
    #expect(edited?.selfLink == "/api/v1/namespaces/default/events/e1")
    #expect(edited?.kind == "Event")
    #expect(session.detailsLink == nil)
  }
}

@MainActor
@Suite struct EventsPageTests {
  @Test func hasTheColumnsOfTheElectronList() {
    let context = ResourceKitFixtures.context(session: ResourceKitFixtures.session())
    let columns = EventsResources.columns(context)
    #expect(
      columns.map(\.id) == ["type", "message", "namespace", "object", "source", "count", "age", "last-seen"])
    #expect(
      columns.map(\.title) == [
        "Type", "Message", "Namespace", "Involved Object", "Source", "Count", "Age", "Last Seen",
      ])
    #expect(columns.filter { $0.sortKey == nil }.map(\.id) == ["message", "source"])
    let list = EventsResources.list
    #expect(list.tableId == "events")
    #expect(list.searchPrompt == "Search Events...")
    #expect(list.defaultSort == ListSortParams(sortBy: "age", orderBy: .asc))
    #expect(list.isConfigurable)
    #expect(!list.isSelectable)
  }

  @Test func sortsTheNewestFirstByAgeAndByLastSeen() throws {
    let context = ResourceKitFixtures.context(session: ResourceKitFixtures.session())
    let columns = EventsResources.columns(context)
    let old = ResourceKitFixtures.event(
      name: "old", involved: ("Pod", "p", "u"), lastTimestamp: "2026-01-01T10:00:00Z", created: "2026-01-01T09:00:00Z")
    let new = ResourceKitFixtures.event(
      name: "new", involved: ("Pod", "p", "u"), lastTimestamp: "2026-01-02T10:00:00Z", created: "2026-01-02T09:00:00Z")
    let never = ResourceKitFixtures.event(name: "never", involved: ("Pod", "p", "u"))
    for id in ["age", "last-seen"] {
      let key = try #require(columns.first { $0.id == id }?.sortKey)
      let sorted = ListSorting.sorted([old, new], by: key, direction: .asc)
      #expect(sorted.map(\.name) == ["new", "old"])
    }
    // `lastTimestamp ? -time : 0`: an event never seen again sorts after the others.
    #expect(EventsResources.lastSeenSortKey(never) == .number(0))
  }

  @Test func searchesTheMessageTheSourceAndTheObject() {
    let event = ResourceKitFixtures.event(name: "e1", involved: ("Pod", "nginx-1", "u"))
    let texts = EventsResources.list.searchFilters.flatMap { $0(event) }
    #expect(texts.contains("message of e1"))
    #expect(texts.contains("nginx-1"))
    #expect(texts.contains("<unknown>"))
    #expect(texts.contains("e1"))
  }

  @Test func linksTheInvolvedObject() {
    let context = ResourceKitFixtures.context(session: ResourceKitFixtures.session())
    let event = ResourceKitFixtures.event(name: "e1", involved: ("Pod", "nginx-1", "u"))
    #expect(EventsResources.involvedObjectLink(event, context: context)?.path == "/api/v1/namespaces/default/pods/nginx-1")
  }

  @Test func listsTheEventsOfAnObjectTheLatestFirst() {
    let pod = ClusterFixtures.pod(uid: "u1", phase: "Running")
    let events = [
      ResourceKitFixtures.event(name: "a", involved: ("Pod", "pod-u1", "u1"), lastTimestamp: "2026-01-01T10:00:00Z"),
      ResourceKitFixtures.event(name: "b", involved: ("Pod", "other", "u2"), lastTimestamp: "2026-01-03T10:00:00Z"),
      ResourceKitFixtures.event(name: "c", involved: ("Pod", "pod-u1", "u1"), lastTimestamp: "2026-01-02T10:00:00Z"),
      ResourceKitFixtures.event(name: "d", involved: ("Pod", "pod-u1", "u1")),
    ]
    #expect(ResourceEventsSection<Pod>.events(of: pod, in: events).map(\.name) == ["c", "a", "d"])
    // A node is found by its name, and only by events about a node.
    let node = ClusterFixtures.node("n1")
    let nodeEvents = [
      ResourceKitFixtures.event(name: "n", involved: ("Node", "n1", "n1")),
      ResourceKitFixtures.event(name: "x", involved: ("Pod", "n1", "n1")),
      ResourceKitFixtures.event(name: "y", involved: ("Node", "n1", "n1-uid")),
    ]
    #expect(ResourceEventsSection<Node>.events(of: node, in: nodeEvents).map(\.name) == ["n"])
  }
}
