/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation
import SidecarClient
import Testing

@testable import AppFeatures

@Suite struct ClusterStateTests {
  static let json: JSONValue = [
    "online": true, "disconnected": false, "accessible": true, "ready": true, "isAdmin": false,
    "allowedNamespaces": ["default", "kube-system"], "resourcesToShow": ["nodes", "apps/deployments", "pods"],
    "knownResources": [], "isGlobalWatchEnabled": true,
  ]

  @Test func readsTheStateOfMain() {
    let state = ClusterState(json: Self.json)
    #expect(state.isReady)
    #expect(state.allowedNamespaces == ["default", "kube-system"])
    #expect(state.isGlobalWatchEnabled)
    #expect(state.shows(apiName: "nodes"))
    #expect(state.shows(apiName: "deployments", group: "apps"))
    #expect(!state.shows(apiName: "deployments"))
    #expect(!state.shows(apiName: "jobs", group: "batch"))
  }

  @Test func aMissingFieldIsTheStateOfAClusterThatIsNotConnected() {
    let state = ClusterState(json: [:])
    #expect(state == ClusterState())
    #expect(state.disconnected)
    #expect(!state.isReady)
  }

  @Test func readyNeedsAvailableToo() {
    var state = ClusterState(json: Self.json)
    state.disconnected = true
    #expect(!state.isReady)
    state.disconnected = false
    state.accessible = false
    #expect(!state.isReady)
  }

  @Test func readsTheRecordOfTheClusterStore() {
    let record = ClusterRecord(
      json: [
        "id": "c1", "contextName": "kind-kind", "accessibleNamespaces": ["a", "b"],
        "preferences": ["clusterName": "Dev"], "metadata": ["version": "v1.31.0", "distribution": "kind", "nodes": 1],
      ])
    #expect(record?.id == "c1")
    #expect(record?.name == "Dev")
    #expect(record?.accessibleNamespaces == ["a", "b"])
    #expect(record?.version == "v1.31.0")
    #expect(record?.distribution == "kind")
    #expect(ClusterRecord(json: ["contextName": "x"]) == nil)
    #expect(ClusterRecord(json: ["id": "c2", "contextName": "ctx"])?.name == "ctx")
    #expect(ClusterRecord(json: ["id": "c2"])?.version == "unknown")
  }

  @Test func readsAConnectionUpdateFromTheArgumentsOfTheBroadcast() {
    let update = ClusterConnectionUpdate(event: [["message": "Authenticating", "level": "info"]])
    #expect(update == ClusterConnectionUpdate(message: "Authenticating", level: .info))
    #expect(ClusterConnectionUpdate(event: ["message": "x", "level": "error"])?.level == .error)
    #expect(ClusterConnectionUpdate(event: [["message": "x", "level": "debug"]]) == nil)
    #expect(ClusterConnectionUpdate(event: [["level": "info"]]) == nil)
    #expect(ClusterConnectionUpdate(event: []) == nil)
  }
}

@MainActor
@Suite struct ClusterSidebarMenuTests {
  static let state = ClusterState(
    online: true, disconnected: false, accessible: true, ready: true,
    resourcesToShow: ["nodes", "pods", "apps/deployments", "configmaps", "events", "namespaces"])

  func registrations(
    state: ClusterState? = Self.state, page: String? = nil, saved: [String: Double] = [:],
    open: @escaping @MainActor (String) -> Void = { _ in }
  ) -> [SidebarItemRegistration] {
    ClusterSidebarMenu.registrations(state: state, page: page, savedOrder: saved, open: open)
  }

  @Test func theIdsAreUniqueAndEveryItemHasItsParent() {
    let ids = ClusterSidebarMenu.entries.map(\.id)
    #expect(Set(ids).count == ids.count)
    for entry in ClusterSidebarMenu.entries {
      if let parent = entry.parentId { #expect(ids.contains(parent)) }
    }
  }

  @Test func theTopLevelOrderIsTheOrderOfTheElectronApp() {
    let tree = SidebarTree.build(registrations())
    #expect(
      tree.map(\.id) == [
        "sidebar-item-cluster-overview", "sidebar-item-nodes", "sidebar-item-workloads", "sidebar-item-config",
        "sidebar-item-network", "sidebar-item-storage", "sidebar-item-namespaces", "sidebar-item-events",
        "sidebar-item-helm", "sidebar-item-user-management", "sidebar-item-custom-resources",
      ])
    #expect(tree.map(\.registration.title).prefix(4) == ["Cluster", "Nodes", "Workloads", "Config"])
  }

  @Test func priorityClassesAreInConfigAndNeedTheirResource() {
    let entry = ClusterSidebarMenu.entries.first { $0.id == "sidebar-item-priority-classes" }
    #expect(entry?.parentId == "sidebar-item-config")
    #expect(entry?.title == "Priority Classes")
    #expect(entry?.orderNumber == 70)
    #expect(entry?.path == "/priorityclasses")

    func shown(_ state: ClusterState) -> Bool {
      let tree = SidebarTree.build(registrations(state: state))
      let config = tree.first { $0.id == "sidebar-item-config" }
      return config?.children.contains { $0.id == "sidebar-item-priority-classes" && $0.isShownInTree } ?? false
    }
    #expect(!shown(Self.state))
    #expect(
      shown(
        ClusterState(
          online: true, disconnected: false, accessible: true, ready: true,
          resourcesToShow: ["scheduling.k8s.io/priorityclasses"])))
  }

  @Test func theChildrenOfWorkloadsFollowTheirOrder() {
    let tree = SidebarTree.build(registrations())
    let workloads = tree.first { $0.id == "sidebar-item-workloads" }
    #expect(
      workloads?.children.filter(\.isShownInTree).map(\.registration.title) == ["Overview", "Pods", "Deployments"])
    // The order of the whole group, shown or not.
    #expect(
      workloads?.children.map(\.registration.title) == [
        "Overview", "Pods", "Deployments", "Daemon Sets", "Stateful Sets", "Replica Sets", "Replication Controllers",
        "Jobs", "Cron Jobs",
      ])
  }

  @Test func theClusterShowsOnlyWhatTheUserMayList() {
    let tree = SidebarTree.build(registrations()).filter(\.isShownInTree)
    #expect(
      tree.map(\.id) == [
        "sidebar-item-cluster-overview", "sidebar-item-nodes", "sidebar-item-workloads", "sidebar-item-config",
        "sidebar-item-network", "sidebar-item-namespaces", "sidebar-item-events", "sidebar-item-helm",
      ])
    #expect(
      tree.first { $0.id == "sidebar-item-network" }?.children.filter(\.isShownInTree).map(\.registration.title)
        == ["Port Forwarding"])
    let config = tree.first { $0.id == "sidebar-item-config" }
    #expect(config?.children.filter(\.isShownInTree).map(\.registration.title) == ["Config Maps"])
    // The pages that always show, whatever the cluster lists.
    #expect(tree.first { $0.id == "sidebar-item-helm" }?.children.count == 2)
  }

  @Test func aClusterThatIsNotReadyShowsNoPage() {
    let tree = SidebarTree.build(registrations(state: nil)).filter(\.isShownInTree)
    // The pages that always show are still there: the workloads overview, the helm pages and the
    // port forwards. Everything that needs a listed resource is not.
    #expect(tree.map(\.id) == ["sidebar-item-workloads", "sidebar-item-network", "sidebar-item-helm"])
  }

  @Test func ingressesShowWithEitherApiGroup() {
    let legacy = ClusterState(disconnected: false, accessible: true, resourcesToShow: ["extensions/ingresses"])
    let modern = ClusterState(disconnected: false, accessible: true, resourcesToShow: ["networking.k8s.io/ingresses"])
    let none = ClusterState(disconnected: false, accessible: true, resourcesToShow: ["ingresses"])
    func shows(_ state: ClusterState) -> Bool {
      let entry = ClusterSidebarMenu.entries.first { $0.id == "sidebar-item-ingresses" }!
      return ClusterSidebarMenu.isEnabled(entry, in: state)
    }
    #expect(shows(legacy))
    #expect(shows(modern))
    #expect(!shows(none))
  }

  @Test func theActivePageMarksItsItemAndItsGroup() {
    let tree = SidebarTree.build(registrations(page: "/pods"))
    let workloads = tree.first { $0.id == "sidebar-item-workloads" }
    #expect(workloads?.isActive == true)
    #expect(workloads?.children.first { $0.id == "sidebar-item-pods" }?.isActive == true)
    #expect(workloads?.children.first { $0.id == "sidebar-item-deployments" }?.isActive == false)
    #expect(tree.first { $0.id == "sidebar-item-config" }?.isActive == false)
  }

  @Test func aRouteMatchesItsOwnPathOnlyUnlessItHasParameters() {
    func active(_ id: String, _ page: String?) -> Bool {
      let entry = ClusterSidebarMenu.entries.first { $0.id == id }!
      return ClusterSidebarMenu.isActive(entry, page: page)
    }
    #expect(active("sidebar-item-pods", "/pods"))
    #expect(active("sidebar-item-pods", "/pods?selected=x"))
    #expect(!active("sidebar-item-pods", "/pods/extra"))
    #expect(!active("sidebar-item-pods", "/podsx"))
    #expect(!active("sidebar-item-pods", nil))
    #expect(active("sidebar-item-helm-releases", "/helm/releases"))
    #expect(active("sidebar-item-helm-releases", "/helm/releases/default/my-release"))
    #expect(!active("sidebar-item-helm-charts", "/helm/releases"))
    #expect(active("sidebar-item-port-forwards", "/port-forwards/8080"))
    #expect(!active("sidebar-item-workloads", "/workloads"))
    #expect(active("sidebar-item-workloads-overview", "/workloads"))
  }

  @Test func aSavedOrderMovesATopLevelItem() {
    let tree = SidebarTree.build(registrations(saved: ["sidebar-item-events": 5]))
    #expect(tree.first?.id == "sidebar-item-events")
  }

  @Test func aClickOpensThePageInTheFrameOfTheCluster() {
    var opened: [String] = []
    let items = registrations { opened.append($0) }
    items.first { $0.id == "sidebar-item-pods" }?.action()
    items.first { $0.id == "sidebar-item-workloads" }?.action()
    #expect(opened == ["/pods"])
  }

  @Test func theStartPageIsTheOverviewWhenTheNodesCanBeListed() {
    #expect(ClusterSidebarMenu.startPage(for: Self.state) == "/overview")
    #expect(ClusterSidebarMenu.startPage(for: ClusterState(disconnected: false, accessible: true)) == "/workloads")
  }
}

@Suite struct NamespaceSelectionTests {
  @MainActor
  func make(
    allowed: [String] = ["default", "kube-system", "apps"], store: [String] = ["default", "kube-system", "apps"],
    accessible: [String] = []
  ) -> NamespaceSelection {
    let suite = "NamespaceSelectionTests.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite)!
    defaults.removePersistentDomain(forName: suite)
    let selection = NamespaceSelection(clusterId: "c1", defaults: defaults)
    selection.allowedNamespaces = allowed
    selection.storeNamespaces = store
    selection.accessibleNamespaces = accessible
    return selection
  }

  @MainActor @Test func searchFiltersByLabelAndValueAndDropsAllNamespacesWhenItDoesNotMatch() {
    let selection = make(allowed: ["default", "kube-system", "Apps", "café"], store: ["default", "kube-system", "Apps", "café"])
    selection.menuOpened()
    #expect(selection.options(matching: "") == selection.options)
    #expect(selection.options(matching: "   ") == selection.options)
    #expect(selection.options(matching: "KUBE") == [.namespace("kube-system")])
    #expect(selection.options(matching: " ps ") == [.namespace("Apps")])
    #expect(selection.options(matching: "cafe") == [.namespace("café")])
    #expect(selection.options(matching: "e-s") == [.namespace("kube-system")])
    // The text searched is "name name", as react-select stringifies label and value.
    #expect(selection.options(matching: "default default") == [.namespace("default")])
    #expect(selection.options(matching: "all") == [.all])
    #expect(selection.options(matching: "zzz") == [])
  }

  @MainActor @Test func aPlainChoiceClosesAndOnlyAToggleKeepsTheMenuOpen() {
    let selection = make()
    selection.menuOpened()
    selection.choose(.namespace("apps"), modifierPressed: false)
    #expect(!selection.didToggle)
    #expect(!selection.modifierReleased())

    selection.choose(.namespace("kube-system"), modifierPressed: true)
    #expect(selection.didToggle)
    #expect(selection.modifierReleased())
    #expect(!selection.modifierReleased())

    selection.choose(.namespace("default"), modifierPressed: true)
    selection.choose(.all, modifierPressed: false)
    #expect(!selection.didToggle)
  }

  @MainActor @Test func startsWithTheDefaultNamespace() {
    let selection = make()
    #expect(selection.selectedNamespaces == ["default"])
    #expect(selection.summary == "Namespace: default")
    #expect(selection.filter.contextNamespaces == ["default"])
  }

  @MainActor @Test func startsWithTheFirstAllowedNamespaceWithoutDefault() {
    #expect(make(allowed: ["a", "b"]).selectedNamespaces == ["a"])
    #expect(make(allowed: []).selectedNamespaces == [])
  }

  @MainActor @Test func allNamespacesPreferTheSettingsThenTheStoreThenTheAllowedOnes() {
    #expect(make(accessible: ["x"]).allNamespaces == ["x"])
    #expect(make().allNamespaces == ["default", "kube-system", "apps"])
    #expect(make(allowed: ["only"], store: []).allNamespaces == ["only"])
  }

  @MainActor @Test func aClickSelectsOneNamespaceAndAllSelectsEverything() {
    let selection = make()
    selection.choose(.namespace("apps"), modifierPressed: false)
    #expect(selection.selectedNamespaces == ["apps"])
    selection.choose(.all, modifierPressed: false)
    #expect(selection.areAllSelectedImplicitly)
    #expect(selection.summary == "All namespaces")
    #expect(selection.contextNamespaces == ["default", "kube-system", "apps"])
    #expect(selection.filter.hasSelectedAll)
  }

  @MainActor @Test func theModifierTogglesNamespaces() {
    let selection = make()
    selection.choose(.namespace("apps"), modifierPressed: true)
    #expect(selection.selectedNamespaces == ["default", "apps"])
    #expect(selection.summary == "Namespaces: default, apps")
    selection.choose(.namespace("default"), modifierPressed: true)
    #expect(selection.selectedNamespaces == ["apps"])
  }

  @MainActor @Test func theModifierWithAllSelectedImplicitlySelectsOne() {
    let selection = make()
    selection.selectAll()
    selection.choose(.namespace("apps"), modifierPressed: true)
    #expect(selection.selectedNamespaces == ["apps"])
  }

  @MainActor @Test func theSelectionIsKeptForTheNextTime() {
    let suite = "NamespaceSelectionTests.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite)!
    defaults.removePersistentDomain(forName: suite)
    NamespaceSelection(clusterId: "c1", defaults: defaults).selectSingle("apps")
    #expect(NamespaceSelection(clusterId: "c1", defaults: defaults).selectedNamespaces == ["apps"])
    #expect(NamespaceSelection(clusterId: "c2", defaults: defaults).selectedNamespaces == [])
  }

  @MainActor @Test func theMenuListsSelectedNamespacesFirstAfterItOpens() {
    let selection = make()
    selection.selectSingle("apps")
    selection.menuOpened()
    #expect(selection.options == [.all, .namespace("apps"), .namespace("default"), .namespace("kube-system")])
    // A click while the menu is open does not reorder it.
    selection.selectSingle("kube-system")
    #expect(selection.options == [.all, .namespace("apps"), .namespace("default"), .namespace("kube-system")])
    #expect(selection.isSelected(.namespace("kube-system")))
    #expect(!selection.isSelected(.all))
  }
}
