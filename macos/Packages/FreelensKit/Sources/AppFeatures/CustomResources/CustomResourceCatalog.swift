/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation
import KubeKit
import Observation

/// The custom resources of a cluster, from its definitions: what the sidebar lists, what the list of
/// a custom resource shows, and where a link to one of its objects leads. It is the definition store
/// that the Electron app keeps subscribed (`customResourceDefinitionsInjectable`), with the custom
/// resources of the discovery of the cluster for a user who may not list the definitions.
@MainActor
@Observable
public final class CustomResourceCatalog {
  /// The definitions of the cluster, ordered by group and name.
  public private(set) var definitions: [CustomResourceDefinition] = []
  public private(set) var isLoaded = false
  /// Whether the definitions could not be listed, as the user may not.
  public private(set) var failedLoading = false

  /// The groups the definitions list shows (`selectedGroups` of the page); all of them while empty.
  public private(set) var selectedGroups: Set<String> = []

  @ObservationIgnored private let stores: ResourceStoreRegistry
  @ObservationIgnored private var watch: ResourceWatch?
  @ObservationIgnored private var task: Task<Void, Never>?

  init(stores: ResourceStoreRegistry) {
    self.stores = stores
  }

  var store: KubeObjectStore<CustomResourceDefinition> {
    stores.store(of: CustomResourceDefinition.self, order: CustomResourceDefinitionsResources.order)
  }

  /// Loads the definitions and keeps them current, until `stop`.
  func start() {
    guard task == nil else { return }
    let store = store
    watch = stores.watch(store)
    task = Task { [weak self] in
      for await snapshot in await store.updates() {
        guard let self else { return }
        self.apply(snapshot.items, isLoaded: snapshot.isLoaded, failedLoading: snapshot.failedLoading)
      }
    }
  }

  func stop() {
    task?.cancel()
    task = nil
    watch?.cancel()
    watch = nil
  }

  func apply(_ items: [CustomResourceDefinition], isLoaded: Bool, failedLoading: Bool) {
    if definitions != items { definitions = items }
    if self.isLoaded != isLoaded { self.isLoaded = isLoaded }
    if self.failedLoading != failedLoading { self.failedLoading = failedLoading }
  }

  func toggleGroup(_ group: String) {
    if selectedGroups.contains(group) { selectedGroups.remove(group) } else { selectedGroups.insert(group) }
  }

  func clearSelectedGroups() {
    selectedGroups = []
  }

  // MARK: Definitions

  /// `getByGroup`: the definition of a group and plural name.
  public func definition(group: String, plural: String) -> CustomResourceDefinition? {
    definitions.first { $0.group == group && $0.pluralName == plural }
  }

  /// `getByObject`: the definition of an object, by its kind and by an API version the definition
  /// has: the preferred one or a served one.
  public func definition(for object: CustomResource) -> CustomResourceDefinition? {
    guard let kind = object.kind, let apiVersion = object.apiVersion else { return nil }
    return definitions.first { definition in
      guard definition.resourceKind == kind else { return false }
      let versions = [definition.version].compactMap { $0 } + definition.servedVersions.map(\.name)
      return versions.contains { apiVersion == "\(definition.group)/\($0)" }
    }
  }

  /// The groups of the Kubernetes API, which hold no custom resource, and any group without a dot
  /// (`kubernetesApiGroups` of the discovery of custom resources).
  static let kubernetesGroups: Set<String> = [
    "admissionregistration.k8s.io", "apiextensions.k8s.io", "apiregistration.k8s.io", "authentication.k8s.io",
    "authorization.k8s.io", "certificates.k8s.io", "coordination.k8s.io", "custom.metrics.k8s.io",
    "discovery.k8s.io", "events.k8s.io", "external.metrics.k8s.io", "flowcontrol.apiserver.k8s.io",
    "internal.apiserver.k8s.io", "metrics.k8s.io", "networking.k8s.io", "node.k8s.io", "rbac.authorization.k8s.io",
    "resource.k8s.io", "scheduling.k8s.io", "storage.k8s.io", "storagemigration.k8s.io",
  ]

  /// The custom resources of the discovery, for a user who may not list the definitions
  /// (`discoveredCustomResourcesInjectable`): empty while the definitions can be listed. Discovery
  /// lists every resource in every version it serves, subresources included, and does not say which
  /// are custom.
  func discovered(in known: [ClusterState.KnownResource]) -> [ClusterState.KnownResource] {
    guard failedLoading else { return [] }
    return known.filter { resource in
      resource.group.contains(".") && !Self.kubernetesGroups.contains(resource.group)
        && !resource.apiName.contains("/")
    }
  }

  /// `inPreferredVersions`: one entry for each custom resource, in its preferred version, which is
  /// the first the discovery lists.
  static func inPreferredVersions(_ resources: [ClusterState.KnownResource]) -> [ClusterState.KnownResource] {
    var seen: Set<String> = []
    return resources.filter { seen.insert("\($0.group)/\($0.apiName)").inserted }
  }

  // MARK: The sidebar

  /// A custom resource of the sidebar.
  public struct Entry: Equatable, Sendable {
    public var group: String
    public var plural: String
    public var kind: String
  }

  /// The custom resources the sidebar lists (`getCustomResources`): the discovered ones when the
  /// definitions could not be listed, else those of the definitions.
  func entries(known: [ClusterState.KnownResource]) -> [Entry] {
    let discovered = discovered(in: known)
    if discovered.isEmpty {
      return definitions.map { Entry(group: $0.group, plural: $0.pluralName, kind: $0.resourceKind) }
    }
    return Self.inPreferredVersions(discovered).enumerated().sorted { left, right in
      if left.element.group != right.element.group { return left.element.group < right.element.group }
      if left.element.apiName != right.element.apiName { return left.element.apiName < right.element.apiName }
      return left.offset < right.offset
    }.map { Entry(group: $0.element.group, plural: $0.element.apiName, kind: $0.element.kind) }
  }

  // MARK: Resources

  /// Where the objects of a custom resource live, with the version of the list: the preferred one
  /// (`getResourceApiBase`).
  func resource(of definition: CustomResourceDefinition, version: String? = nil) -> KubeResource? {
    definition.customResource(version: version)
  }

  /// A resource per served version of each definition, for the links that name an object by its kind
  /// and API version.
  func resources(known: [ClusterState.KnownResource]) -> [KubeResource] {
    let fromDefinitions = definitions.flatMap { definition -> [KubeResource] in
      var versions = definition.servedVersions.map(\.name)
      if let preferred = definition.version, !versions.contains(preferred) { versions.append(preferred) }
      return versions.compactMap { definition.customResource(version: $0) }
    }
    let fromDiscovery = discovered(in: known).map {
      KubeResource(group: $0.group, version: $0.version, plural: $0.apiName, kind: $0.kind, isNamespaced: $0.namespaced)
    }
    return fromDefinitions + fromDiscovery
  }

  /// The resource of the object a link names, when a definition or the discovery has the custom
  /// resource: the version of the link when it is served, else the preferred one. `nil` for any
  /// other link.
  func resource(for link: ResourceLink, known: [ClusterState.KnownResource]) -> KubeResource? {
    if let definition = definition(group: link.group, plural: link.plural) {
      let served = definition.servedVersions.map(\.name)
      let version = served.contains(link.version) || definition.version == link.version ? link.version : nil
      return definition.customResource(version: version)
    }
    let matching = discovered(in: known).filter { $0.group == link.group && $0.apiName == link.plural }
    guard let first = matching.first else { return nil }
    let chosen = matching.first { $0.version == link.version } ?? first
    return KubeResource(
      group: chosen.group, version: chosen.version, plural: chosen.apiName, kind: chosen.kind,
      isNamespaced: chosen.namespaced)
  }

  /// What the list of a custom resource needs of it (`ListedCustomResource`): from its definition
  /// or, for a user who may not list the definitions, from the discovery.
  func listed(group: String, plural: String, known: [ClusterState.KnownResource]) -> ListedCustomResource? {
    if let definition = definition(group: group, plural: plural), let version = definition.preferredVersion,
      let resource = definition.customResource()
    {
      return ListedCustomResource(
        group: definition.group, kind: definition.resourceKind, plural: definition.pluralName, resource: resource,
        // Columns with a priority above 0 are in the details only.
        columns: definition.printerColumns(ignorePriority: false),
        unservedVersion: version.served == true || definition.apiVersion == "apiextensions.k8s.io/v1beta1"
          ? nil : version.name)
    }
    let found = Self.inPreferredVersions(discovered(in: known)).first { $0.group == group && $0.apiName == plural }
    guard let found else { return nil }
    return ListedCustomResource(
      group: found.group, kind: found.kind, plural: found.apiName,
      resource: KubeResource(
        group: found.group, version: found.version, plural: found.apiName, kind: found.kind,
        isNamespaced: found.namespaced),
      columns: [], unservedVersion: nil)
  }
}

/// A custom resource a list shows.
struct ListedCustomResource: Equatable {
  var group: String
  var kind: String
  var plural: String
  var resource: KubeResource
  /// The printer columns of the list, without `Age`.
  var columns: [AdditionalPrinterColumn]
  /// The preferred version when the cluster does not serve it.
  var unservedVersion: String?
}
