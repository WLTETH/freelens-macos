/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation
import KubeKit
import DesignSystem
import Observation
import Synchronization

/// The Prometheus numbers of the nodes (`NodeMetricData`): the series of each metric, which a node
/// finds by its name in one of three labels.
public struct NodePrometheusMetrics: Sendable, Equatable {
  public struct Series: Sendable, Equatable {
    public var node: String?
    public var instance: String?
    public var kubernetesNode: String?
    /// The last value of the series.
    public var value: Double?

    public init(node: String? = nil, instance: String? = nil, kubernetesNode: String? = nil, value: Double?) {
      self.node = node
      self.instance = instance
      self.kubernetesNode = kubernetesNode
      self.value = value
    }
  }

  /// By metric name: `cpuUsage`, `cpuCapacity`, `memoryUsage`, `workloadMemoryUsage`,
  /// `memoryAllocatableCapacity`, `fsUsage` and `fsSize`.
  public var series: [String: [Series]]

  public init(series: [String: [Series]]) {
    self.series = series
  }

  /// `getLastMetricValues` for one metric: the last value of the series of the node, 0 when it has none.
  func last(_ metric: String, node name: String) -> Double {
    let found = series[metric]?.first { $0.node == name || $0.instance == name || $0.kubernetesNode == name }
    return found?.value ?? 0
  }
}

/// Where the nodes get their Prometheus numbers (`requestAllNodeMetrics`). The metrics feature sets
/// `request`: the list works without it, and shows the usage of the metrics server only.
@MainActor
@Observable
public final class NodeMetricsProvider {
  public static let shared = NodeMetricsProvider()

  /// Asks the Prometheus of the cluster for the metrics of every node.
  public var request: (@Sendable (_ clusterId: String) async throws -> NodePrometheusMetrics)?

  public init() {}
}

/// The CPU and memory a node uses, from the metrics server.
struct NodeKubeUsage: Equatable {
  var cpu: Double
  var memory: Double

  static let unknown = NodeKubeUsage(cpu: .nan, memory: .nan)
}

/// What the node list shows besides the nodes: the usage from the metrics server, the numbers of
/// Prometheus, and the pods of every namespace. It loads them while the page shows.
@MainActor
@Observable
final class NodesPageModel {
  /// The seconds between two loads of the metrics (`interval(30, ...)`).
  static let refreshSeconds = 30

  /// The usage by node name; a sort key reads it from any thread.
  nonisolated let index = NodeMetricsIndex()
  private(set) var version = 0
  private(set) var pods: [Pod] = []
  private(set) var podsLoaded = false

  @ObservationIgnored private var subscription: KubeSubscription?

  // MARK: Reading

  func kubeUsage(of node: Node) -> NodeKubeUsage {
    _ = version
    return index.usage(of: node)
  }

  /// `getLastMetricValues`: the values of `metrics` for the node; none while Prometheus has not answered.
  func lastValues(of node: Node, _ metrics: [String]) -> [Double] {
    _ = version
    return index.lastValues(of: node, metrics)
  }

  /// The usage and the capacity of Prometheus for the node, `nil` while it has not answered.
  func prometheusValues(of node: Node, usage: String, capacity: String) -> (usage: Double?, capacity: Double?) {
    let values = lastValues(of: node, [usage, capacity])
    return (values.first, values.count > 1 ? values[1] : nil)
  }

  // MARK: Loading

  /// Watches the pods of every namespace and loads the metrics, until the task ends.
  func run(session: ClusterSession, notifications: NotificationStore?) async {
    await withTaskGroup(of: Void.self) { group in
      group.addTask { await self.runPods(session: session, notifications: notifications) }
      group.addTask { await self.runMetrics(session: session) }
    }
  }

  /// `loadPodsFromAllNamespaces` together with `subscribeStores`: the pods of every namespace, whatever
  /// the namespaces selected. A failed load shows as a notification.
  func runPods(session: ClusterSession, notifications: NotificationStore?) async {
    let store = session.pods
    let updates = await store.updates()
    let loading = Task { @MainActor [weak self] in
      await session.loadNamespaces()
      await store.loadAll(namespaces: session.allNamespaceNames) { error in
        let message = ResourceErrors.message(error)
        Task { @MainActor in notifications?.showError("Can not load Pods. \(message)") }
      }
      guard !Task.isCancelled else { return }
      self?.subscription = await store.subscribe()
    }
    defer {
      loading.cancel()
      subscription?.cancel()
      subscription = nil
    }
    for await snapshot in updates {
      pods = snapshot.items
      podsLoaded = snapshot.isLoaded
    }
  }

  /// Loads the metrics now and after each period. The next load starts when the previous one has ended.
  func runMetrics(session: ClusterSession) async {
    while !Task.isCancelled {
      await loadMetrics(session: session)
      try? await Task.sleep(for: .seconds(Self.refreshSeconds))
    }
  }

  func loadMetrics(session: ClusterSession) async {
    // The metrics server and Prometheus load one after the other, as `metricsWatcher` does.
    if let list = try? await session.client.list(NodeMetrics.self, resource: NodeMetrics.resource) {
      index.replaceKube(list.items)
    }
    if Task.isCancelled { return }
    if let request = NodeMetricsProvider.shared.request, let answer = try? await request(session.clusterId) {
      index.replacePrometheus(answer)
    }
    version += 1
  }
}

/// The usage of the nodes, safe to read from a sort key.
final class NodeMetricsIndex: Sendable {
  private struct State {
    var kube: [String: NodeKubeUsage] = [:]
    var prometheus: NodePrometheusMetrics?
  }

  private let state = Mutex(State())

  func replaceKube(_ items: [NodeMetrics]) {
    var map: [String: NodeKubeUsage] = [:]
    for item in items { map[item.name] = Self.usage(of: item) }
    state.withLock { $0.kube = map }
  }

  func replacePrometheus(_ metrics: NodePrometheusMetrics) {
    state.withLock { $0.prometheus = metrics }
  }

  func usage(of node: Node) -> NodeKubeUsage {
    state.withLock { $0.kube[node.name] } ?? .unknown
  }

  /// One value for each metric, or none before Prometheus has answered.
  func lastValues(of node: Node, _ metrics: [String]) -> [Double] {
    guard let prometheus = state.withLock({ $0.prometheus }) else { return [] }
    return metrics.map { prometheus.last($0, node: node.name) }
  }

  /// `getNodeKubeMetrics`: a node with metrics and no usage reads 0.
  static func usage(of metrics: NodeMetrics) -> NodeKubeUsage {
    guard let usage = metrics.usage else { return NodeKubeUsage(cpu: 0, memory: 0) }
    let cpu = usage.cpu.flatMap(KubeQuantity.cpuCores) ?? 0
    let memory = usage.memory.flatMap(KubeQuantity.bytes) ?? 0
    return NodeKubeUsage(cpu: cpu.isNaN ? 0 : cpu, memory: memory.isNaN ? 0 : memory)
  }
}
