/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation
import KubeKit
import Observation

/// What the overview of a cluster shows: the nodes, the events and the pods that the warnings
/// need, kept current by their watches while the overview is open.
@MainActor
@Observable
public final class ClusterOverviewModel {
  public let clusterId: String
  let session: ClusterSession
  private let frame: ClusterFrameModel

  public private(set) var nodes: [Node] = []
  public private(set) var nodesLoaded = false
  public private(set) var events: [KubeEvent] = []
  public private(set) var eventsLoaded = false
  public private(set) var pods: [Pod] = []
  /// The address of the API server, `nil` while it is read and when main has none.
  public private(set) var apiServer: String?
  public private(set) var apiServerLoaded = false

  @ObservationIgnored private var tasks: [Task<Void, Never>] = []
  @ObservationIgnored private var subscriptions: [KubeSubscription] = []

  init(clusterId: String, session: ClusterSession, frame: ClusterFrameModel) {
    self.clusterId = clusterId
    self.session = session
    self.frame = frame
  }

  /// `nodeStore.isLoaded && eventStore.isLoaded`: the overview shows a spinner until then.
  public var isLoaded: Bool { nodesLoaded && eventsLoaded }

  /// The version of the cluster that the strip shows.
  public var version: String { frame.records[clusterId]?.version ?? "unknown" }
  public var distribution: String { frame.records[clusterId]?.distribution ?? "unknown" }
  public var contextName: String { frame.records[clusterId]?.contextName ?? "" }

  public var summary: ClusterInfoSummary.NodeSummary {
    ClusterInfoSummary.summarize(nodes: nodes, apiServerVersion: version)
  }

  public var issues: [ClusterIssue] {
    ClusterIssues.warnings(nodes: nodes, events: events, pods: pods)
  }

  /// Loads the stores and keeps them current until `stop`.
  func start() {
    guard tasks.isEmpty else { return }
    let session = session
    let frame = frame
    let clusterId = clusterId

    tasks.append(
      Task { [weak self] in
        let updates = await session.nodes.updates()
        let loading = Task { [weak self] in
          await session.nodes.loadAll()
          let subscription = await session.nodes.subscribe()
          self?.subscriptions.append(subscription)
        }
        for await snapshot in updates {
          guard let self else { return }
          self.nodes = snapshot.items
          self.nodesLoaded = snapshot.isLoaded
        }
        loading.cancel()
      })

    tasks.append(
      Task { [weak self] in
        let updates = await session.pods.updates()
        let loading = Task { [weak self] in
          await session.pods.loadAll()
          let subscription = await session.pods.subscribe()
          self?.subscriptions.append(subscription)
        }
        for await snapshot in updates {
          guard let self else { return }
          self.pods = snapshot.items
        }
        loading.cancel()
      })

    // The issues list the events of every namespace, so the namespaces load first, as
    // `ClusterIssues` does before it loads the events.
    tasks.append(
      Task { [weak self] in
        let updates = await session.events.updates()
        let loading = Task { [weak self] in
          await session.loadNamespaces()
          await session.events.loadAll(namespaces: session.allNamespaceNames)
          let subscription = await session.events.subscribe()
          self?.subscriptions.append(subscription)
        }
        for await snapshot in updates {
          guard let self else { return }
          self.events = snapshot.items
          self.eventsLoaded = snapshot.isLoaded
        }
        loading.cancel()
      })

    tasks.append(
      Task { [weak self] in
        let url = await frame.apiServerURL(of: clusterId)
        self?.apiServer = url
        self?.apiServerLoaded = true
      })
  }

  func stop() {
    for task in tasks { task.cancel() }
    tasks.removeAll()
    for subscription in subscriptions { subscription.cancel() }
    subscriptions.removeAll()
  }
}
