/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation

/// One item of the built-in menu of the sidebar of a cluster: an item the Electron app registers
/// with `sidebarItemInjectionToken` in `packages/core/src/renderer/components/*`.
public struct ClusterSidebarEntry: Equatable, Sendable {
  public var id: String
  public var parentId: String?
  public var title: String
  public var systemImage: String?
  public var orderNumber: Double
  /// The path of the page in the frame of the cluster, such as `/pods`. `nil` for a group, which
  /// only opens and closes its items.
  public var path: String?
  /// Whether the page also has paths below `path`, as a route with optional parameters has.
  public var hasSubpaths: Bool
  /// The resources of which the user needs to list one for the page to show. Empty when the page
  /// always shows.
  public var resources: [Resource]

  public struct Resource: Equatable, Sendable {
    public var apiName: String
    public var group: String
  }

  init(
    _ id: String, parent: String? = nil, _ title: String, symbol: String? = nil, order: Double, path: String? = nil,
    subpaths: Bool = false, resources: [Resource] = []
  ) {
    self.id = id
    parentId = parent
    self.title = title
    systemImage = symbol
    orderNumber = order
    self.path = path
    hasSubpaths = subpaths
    self.resources = resources
  }
}

extension ClusterSidebarEntry.Resource {
  fileprivate init(_ apiName: String, _ group: String = "") {
    self.init(apiName: apiName, group: group)
  }
}

/// The menu of the cluster sidebar: its groups and pages, with the order, the titles and the
/// routes of the Electron app, and which of them the cluster shows.
///
/// The pages of a group are shown by the feature that owns the page: a feature gives the content
/// of a path to the shell through a `ShellPageProvider`, and the item here opens it.
public enum ClusterSidebarMenu {
  public enum ID {
    public static let clusterOverview = "sidebar-item-cluster-overview"
    public static let nodes = "sidebar-item-nodes"
    public static let workloads = "sidebar-item-workloads"
    public static let config = "sidebar-item-config"
    public static let network = "sidebar-item-network"
    public static let storage = "sidebar-item-storage"
    public static let namespaces = "sidebar-item-namespaces"
    public static let events = "sidebar-item-events"
    public static let helm = "sidebar-item-helm"
    public static let userManagement = "sidebar-item-user-management"
    public static let customResources = "sidebar-item-custom-resources"
  }

  /// The page the frame of a cluster opens with, when the user may list the nodes
  /// (`start-url.injectable.ts`).
  public static let overviewPath = "/overview"
  /// The page it opens with otherwise.
  public static let workloadsOverviewPath = "/workloads"

  private typealias Entry = ClusterSidebarEntry
  private typealias Resource = ClusterSidebarEntry.Resource

  /// The default order of the groups (`sidebarMenuItemIds`).
  public static let groupOrder: [String: Double] = [
    ID.clusterOverview: 10, ID.nodes: 20, ID.workloads: 30, ID.config: 40, ID.network: 50, ID.storage: 60,
    ID.namespaces: 70, ID.events: 80, ID.helm: 90, ID.userManagement: 100, ID.customResources: 110,
  ]

  public static let entries: [ClusterSidebarEntry] = [
    Entry(
      ID.clusterOverview, "Cluster", symbol: "circle.hexagongrid", order: 10, path: overviewPath,
      resources: [Resource("nodes")]),
    Entry(
      ID.nodes, "Nodes", symbol: "server.rack", order: 20, path: "/nodes", resources: [Resource("nodes")]),

    Entry(ID.workloads, "Workloads", symbol: "square.grid.2x2", order: 30),
    Entry("sidebar-item-workloads-overview", parent: ID.workloads, "Overview", order: 10, path: "/workloads"),
    Entry(
      "sidebar-item-pods", parent: ID.workloads, "Pods", order: 20, path: "/pods", resources: [Resource("pods")]),
    Entry(
      "sidebar-item-deployments", parent: ID.workloads, "Deployments", order: 30, path: "/deployments",
      resources: [Resource("deployments", "apps")]),
    Entry(
      "sidebar-item-daemon-sets", parent: ID.workloads, "Daemon Sets", order: 40, path: "/daemonsets",
      resources: [Resource("daemonsets", "apps")]),
    Entry(
      "sidebar-item-stateful-sets", parent: ID.workloads, "Stateful Sets", order: 50, path: "/statefulsets",
      resources: [Resource("statefulsets", "apps")]),
    Entry(
      "sidebar-item-replica-sets", parent: ID.workloads, "Replica Sets", order: 60, path: "/replicasets",
      resources: [Resource("replicasets", "apps")]),
    Entry(
      "sidebar-item-replication-controller", parent: ID.workloads, "Replication Controllers", order: 61,
      path: "/replication-controllers", resources: [Resource("replicationcontrollers")]),
    Entry(
      "sidebar-item-jobs", parent: ID.workloads, "Jobs", order: 70, path: "/jobs",
      resources: [Resource("jobs", "batch")]),
    Entry(
      "sidebar-item-cron-jobs", parent: ID.workloads, "Cron Jobs", order: 80, path: "/cronjobs",
      resources: [Resource("cronjobs", "batch")]),

    Entry(ID.config, "Config", symbol: "list.bullet", order: 40),
    Entry(
      "sidebar-item-config-maps", parent: ID.config, "Config Maps", order: 10, path: "/configmaps",
      resources: [Resource("configmaps")]),
    Entry(
      "sidebar-item-secrets", parent: ID.config, "Secrets", order: 20, path: "/secrets",
      resources: [Resource("secrets")]),
    Entry(
      "sidebar-item-resource-quotas", parent: ID.config, "Resource Quotas", order: 30, path: "/resourcequotas",
      resources: [Resource("resourcequotas")]),
    Entry(
      "sidebar-item-limit-ranges", parent: ID.config, "Limit Ranges", order: 40, path: "/limitranges",
      resources: [Resource("limitranges")]),
    Entry(
      "sidebar-item-horizontal-pod-autoscalers", parent: ID.config, "Horizontal Pod Autoscalers", order: 50,
      path: "/hpa", resources: [Resource("horizontalpodautoscalers", "autoscaling")]),
    Entry(
      "sidebar-item-vertical-pod-autoscalers", parent: ID.config, "Vertical Pod Autoscalers", order: 50,
      path: "/vpa", resources: [Resource("verticalpodautoscalers", "autoscaling.k8s.io")]),
    Entry(
      "sidebar-item-pod-disruption-budgets", parent: ID.config, "Pod Disruption Budgets", order: 60,
      path: "/poddisruptionbudgets", resources: [Resource("poddisruptionbudgets", "policy")]),
    Entry(
      "sidebar-item-runtime-classes", parent: ID.config, "Runtime Classes", order: 70, path: "/runtimeclasses",
      resources: [Resource("runtimeclasses", "node.k8s.io")]),
    Entry(
      "sidebar-item-priority-classes", parent: ID.config, "Priority Classes", order: 70, path: "/priorityclasses",
      resources: [Resource("priorityclasses", "scheduling.k8s.io")]),
    Entry(
      "sidebar-item-leases", parent: ID.config, "Leases", order: 80, path: "/leases",
      resources: [Resource("leases", "coordination.k8s.io")]),
    Entry(
      "sidebar-item-mutating-webhook-configurations", parent: ID.config, "Mutating Webhook Configs", order: 100,
      path: "/mutatingwebhookconfigurations",
      resources: [Resource("mutatingwebhookconfigurations", "admissionregistration.k8s.io")]),
    Entry(
      "sidebar-item-validating-webhook-configurations", parent: ID.config, "Validating Webhook Configs", order: 100,
      path: "/validatingwebhookconfigurations",
      resources: [Resource("validatingwebhookconfigurations", "admissionregistration.k8s.io")]),
    Entry(
      "sidebar-item-validating-admission-policies", parent: ID.config, "Validating Admission Policies", order: 110,
      path: "/validatingadmissionpolicies",
      resources: [Resource("validatingadmissionpolicies", "admissionregistration.k8s.io")]),
    Entry(
      "sidebar-item-validating-admission-policy-bindings", parent: ID.config, "Validating Admission Policy Bindings",
      order: 120, path: "/validatingadmissionpolicybindings",
      resources: [Resource("validatingadmissionpolicybindings", "admissionregistration.k8s.io")]),
    Entry(
      "sidebar-item-mutating-admission-policies", parent: ID.config, "Mutating Admission Policies", order: 130,
      path: "/mutatingadmissionpolicies",
      resources: [Resource("mutatingadmissionpolicies", "admissionregistration.k8s.io")]),
    Entry(
      "sidebar-item-mutating-admission-policy-bindings", parent: ID.config, "Mutating Admission Policy Bindings",
      order: 140, path: "/mutatingadmissionpolicybindings",
      resources: [Resource("mutatingadmissionpolicybindings", "admissionregistration.k8s.io")]),

    Entry(ID.network, "Network", symbol: "point.3.connected.trianglepath.dotted", order: 50),
    Entry(
      "sidebar-item-services", parent: ID.network, "Services", order: 10, path: "/services",
      resources: [Resource("services")]),
    Entry(
      "sidebar-item-endpoint-slices", parent: ID.network, "Endpoint Slices", order: 20, path: "/endpoint-slices",
      resources: [Resource("endpointslices", "discovery.k8s.io")]),
    Entry(
      "sidebar-item-endpoints", parent: ID.network, "Endpoints", order: 21, path: "/endpoints",
      resources: [Resource("endpoints")]),
    Entry(
      "sidebar-item-ingresses", parent: ID.network, "Ingresses", order: 30, path: "/ingresses",
      resources: [Resource("ingresses", "networking.k8s.io"), Resource("ingresses", "extensions")]),
    Entry(
      "sidebar-item-ingress-classes", parent: ID.network, "Ingress Classes", order: 31, path: "/ingress-classes",
      resources: [Resource("ingressclasses", "networking.k8s.io")]),
    Entry(
      "sidebar-item-network-policies", parent: ID.network, "Network Policies", order: 40, path: "/network-policies",
      resources: [Resource("networkpolicies", "networking.k8s.io")]),
    Entry(
      "sidebar-item-port-forwards", parent: ID.network, "Port Forwarding", order: 50, path: "/port-forwards",
      subpaths: true),

    Entry(ID.storage, "Storage", symbol: "externaldrive", order: 60),
    Entry(
      "sidebar-item-persistent-volume-claims", parent: ID.storage, "Persistent Volume Claims", order: 10,
      path: "/persistent-volume-claims", resources: [Resource("persistentvolumeclaims")]),
    Entry(
      "sidebar-item-persistent-volumes", parent: ID.storage, "Persistent Volumes", order: 20,
      path: "/persistent-volumes", resources: [Resource("persistentvolumes")]),
    Entry(
      "sidebar-item-storage-classes", parent: ID.storage, "Storage Classes", order: 30, path: "/storage-classes",
      resources: [Resource("storageclasses", "storage.k8s.io")]),

    Entry(
      ID.namespaces, "Namespaces", symbol: "square.3.layers.3d", order: 70, path: "/namespaces",
      resources: [Resource("namespaces")]),
    Entry(ID.events, "Events", symbol: "clock", order: 80, path: "/events", resources: [Resource("events")]),

    Entry(ID.helm, "Helm", symbol: "helm", order: 90),
    Entry("sidebar-item-helm-charts", parent: ID.helm, "Charts", order: 10, path: "/helm/charts", subpaths: true),
    Entry(
      "sidebar-item-helm-releases", parent: ID.helm, "Releases", order: 20, path: "/helm/releases", subpaths: true),

    Entry(ID.userManagement, "User Management", symbol: "lock.shield", order: 100),
    Entry(
      "sidebar-item-service-accounts", parent: ID.userManagement, "Service Accounts", order: 10,
      path: "/service-accounts", resources: [Resource("serviceaccounts")]),
    Entry(
      "sidebar-item-cluster-roles", parent: ID.userManagement, "Cluster Roles", order: 20, path: "/cluster-roles",
      resources: [Resource("clusterroles", "rbac.authorization.k8s.io")]),
    Entry(
      "sidebar-item-roles", parent: ID.userManagement, "Roles", order: 30, path: "/roles",
      resources: [Resource("roles", "rbac.authorization.k8s.io")]),
    Entry(
      "sidebar-item-cluster-role-bindings", parent: ID.userManagement, "Cluster Role Bindings", order: 40,
      path: "/cluster-role-bindings", resources: [Resource("clusterrolebindings", "rbac.authorization.k8s.io")]),
    Entry(
      "sidebar-item-role-bindings", parent: ID.userManagement, "Role Bindings", order: 50, path: "/role-bindings",
      resources: [Resource("rolebindings", "rbac.authorization.k8s.io")]),
    Entry(
      "sidebar-item-pod-security-policies", parent: ID.userManagement, "Pod Security Policies", order: 60,
      path: "/pod-security-policies", resources: [Resource("podsecuritypolicies", "policy")]),

    Entry(ID.customResources, "Custom Resources", symbol: "puzzlepiece.extension", order: 110),
    Entry(
      "sidebar-item-custom-resource-definitions", parent: ID.customResources, "Definitions", order: 0,
      path: "/crd/definitions", resources: [Resource("customresourcedefinitions", "apiextensions.k8s.io")]),
  ]

  /// The page of the frame of a cluster that a path of the Electron app opens, as the start page
  /// does: the overview of the cluster when the user may list the nodes, else the overview of the
  /// workloads.
  public static func startPage(for state: ClusterState) -> String {
    state.shows(apiName: "nodes") ? overviewPath : workloadsOverviewPath
  }

  /// Whether the cluster shows the page of `entry`: `route.isEnabled` of the Electron app.
  public static func isEnabled(_ entry: ClusterSidebarEntry, in state: ClusterState) -> Bool {
    entry.resources.isEmpty || entry.resources.contains { state.shows(apiName: $0.apiName, group: $0.group) }
  }

  /// Whether `page` is the page of `entry`. A route matches its own path exactly, as
  /// `routeIsActive` does; a route with parameters also matches the paths below it. A query or a
  /// fragment does not count.
  public static func isActive(_ entry: ClusterSidebarEntry, page: String?) -> Bool {
    guard let path = entry.path, let page else { return false }
    let end = page.firstIndex { $0 == "?" || $0 == "#" } ?? page.endIndex
    let current = page[..<end].hasSuffix("/") && page[..<end].count > 1 ? String(page[..<end].dropLast()) : String(page[..<end])
    if current == path { return true }
    return entry.hasSubpaths && current.hasPrefix(path + "/")
  }

  /// The items for the sidebar tree of a cluster.
  /// - Parameters:
  ///   - state: What the cluster lets the user list. Without a state, no page shows.
  ///   - page: The page that is open in the frame of the cluster.
  ///   - savedOrder: The order the user saved for items by id (`clusterPageMenuOrder` of the
  ///     preferences), which wins over the default of a group.
  ///   - open: Opens the page of a path in the frame of the cluster.
  @MainActor
  public static func registrations(
    state: ClusterState?, page: String?, savedOrder: [String: Double] = [:],
    open: @escaping @MainActor (String) -> Void
  ) -> [SidebarItemRegistration] {
    let state = state ?? ClusterState()
    return entries.map { entry in
      let isGroup = entry.path == nil
      let isTopLevel = entry.parentId == nil
      return SidebarItemRegistration(
        id: entry.id, parentId: entry.parentId, title: entry.title, systemImage: entry.systemImage,
        orderNumber: isTopLevel ? savedOrder[entry.id] ?? entry.orderNumber : entry.orderNumber,
        isActive: isGroup ? nil : isActive(entry, page: page),
        isVisible: isGroup ? nil : isEnabled(entry, in: state),
        action: { if let path = entry.path { open(path) } })
    }
  }
}
