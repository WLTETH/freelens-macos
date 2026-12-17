/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation
import KubeKit
import Observation
import SidecarClient
import os

/// What the pages of one cluster share: the client of its API, the stores of the kinds that more
/// than one page needs, and the namespaces the user selected. It is the cluster frame of the
/// Electron app, which holds the same objects as singletons.
@MainActor
@Observable
public final class ClusterSession {
  public let clusterId: String
  public let client: KubeClient
  public let selection: NamespaceSelection
  public let nodes: KubeObjectStore<Node>
  public let pods: KubeObjectStore<Pod>
  public let namespaces: KubeObjectStore<Namespace>
  /// The events of the cluster, the most recent first, as the event store of the Electron app keeps
  /// them: at most 1000 per request, applied every five seconds.
  public let events: KubeObjectStore<KubeEvent>
  /// The stores of every kind, these four included, and their watches.
  public let stores: ResourceStoreRegistry
  /// The custom resources of the cluster, from its definitions.
  public let customResources: CustomResourceCatalog
  /// Whether the cluster answers the probe of the watches that wait for it.
  public let reachability: ClusterReachability
  /// One probe for the failed watches of every store of the cluster (`watchReconnectInjectable`).
  @ObservationIgnored let reconnect: SharedWatchReconnect
  /// The self link of the object whose details are open, as the `kube-details` parameter of the
  /// Electron app: the details panel of the cluster shows it over any page.
  public var detailsLink: String?

  private static let logger = Logger(subsystem: "app.freelens", category: "ClusterSession")

  @ObservationIgnored private var tasks: [Task<Void, Never>] = []
  @ObservationIgnored private var namespaceSubscription: KubeSubscription?
  @ObservationIgnored private var namespacesLoading: Task<Void, Never>?

  /// `reconnectSleep` is the wait of the probe and the backoff of the watches; tests shorten it.
  public init(
    clusterId: String, client: KubeClient, selection: NamespaceSelection,
    reconnectSleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
  ) {
    self.clusterId = clusterId
    self.client = client
    self.selection = selection
    let reachability = ClusterReachability()
    self.reachability = reachability
    let reconnect = SharedWatchReconnect(
      probe: { await client.isReachable() }, sleep: reconnectSleep, onUnreachableChange: reachability.reporter())
    self.reconnect = reconnect
    nodes = KubeObjectStore(client: client, resource: Node.resource, reconnect: reconnect)
    pods = KubeObjectStore(client: client, resource: Pod.resource, filter: selection.filter, reconnect: reconnect)
    namespaces = KubeObjectStore(client: client, resource: Namespace.resource, reconnect: reconnect)
    events = KubeObjectStore(
      client: client, resource: KubeEvent.resource, filter: selection.filter,
      options: .init(limit: 1000, flushDelay: .seconds(5)), reconnect: reconnect,
      order: { left, right in
        // `-getCreationTimestamp()`: an event without a time counts as now, the newest.
        let now = Date()
        return (left.creationDate ?? now) > (right.creationDate ?? now)
      })
    stores = ResourceStoreRegistry(client: client, selection: selection, reconnect: reconnect)
    stores.register(nodes)
    stores.register(pods)
    stores.register(namespaces)
    stores.register(events)
    customResources = CustomResourceCatalog(stores: stores)
    stores.prepare = { [weak self] in await self?.loadNamespaces() }
  }

  /// Follows the selection of namespaces with the filters of the stores that depend on it.
  public func start() {
    guard tasks.isEmpty else { return }
    customResources.start()
    tasks.append(
      Task { [weak self] in
        guard let selection = self?.selection else { return }
        for await filter in Observations({ selection.filter }) {
          guard let self else { return }
          await self.stores.setFilter(filter)
        }
      })
  }

  /// Ends every watch of the session.
  public func stop() {
    for task in tasks { task.cancel() }
    tasks.removeAll()
    namespaceSubscription?.cancel()
    namespaceSubscription = nil
    namespacesLoading?.cancel()
    namespacesLoading = nil
    customResources.stop()
    stores.stop()
  }

  /// Loads the namespaces of the cluster once, and follows their changes. A cluster that the user
  /// limited to some namespaces keeps its own list, as the namespace store does: it starts no
  /// watch.
  public func loadNamespaces() async {
    if let namespacesLoading {
      await namespacesLoading.value
      return
    }
    let loading = Task { @MainActor [weak self] in
      guard let self else { return }
      if !self.selection.accessibleNamespaces.isEmpty {
        self.selection.storeNamespaces = self.selection.accessibleNamespaces
        return
      }
      await self.namespaces.loadAll(namespaces: [])
      self.namespaceSubscription = await self.namespaces.subscribe()
      let updates = await self.namespaces.updates()
      self.tasks.append(
        Task { [weak self] in
          for await snapshot in updates {
            guard let self else { return }
            self.selection.storeNamespaces = snapshot.items.map(\.name)
          }
        })
    }
    namespacesLoading = loading
    await loading.value
  }

  /// The names of the namespaces to load the events of: all of them.
  public var allNamespaceNames: [String] { selection.allNamespaces }
}

/// `watchReconnect.isClusterUnreachable` for the views: true while the cluster does not answer the
/// probe of the watches that wait for it, so that a list can say it may be out of date.
@MainActor
@Observable
public final class ClusterReachability {
  public private(set) var isClusterUnreachable = false
  @ObservationIgnored private var lastReport = 0

  public init() {}

  /// The callback for `SharedWatchReconnect`, which calls it on its actor. Each change reaches the
  /// main actor in a task of its own, so a number keeps a late one from undoing a newer one.
  nonisolated func reporter() -> @Sendable (Bool) -> Void {
    let reports = OSAllocatedUnfairLock(initialState: 0)
    return { [weak self] value in
      let report = reports.withLock { count in
        count += 1
        return count
      }
      Task { @MainActor in self?.apply(value, report: report) }
    }
  }

  func apply(_ value: Bool, report: Int) {
    guard report > lastReport else { return }
    lastReport = report
    isClusterUnreachable = value
  }
}
