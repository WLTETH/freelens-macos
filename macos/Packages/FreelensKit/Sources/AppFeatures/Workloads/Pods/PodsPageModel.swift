/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation
import KubeKit
import Observation
import Synchronization

/// The CPU and memory a pod uses.
struct PodUsage: Equatable {
  /// Cores, or `NaN` when the cluster has no metrics for the pod.
  var cpu: Double
  /// Bytes, or `NaN`.
  var memory: Double

  static let unknown = PodUsage(cpu: .nan, memory: .nan)
}

/// What the pod list shows besides the pods: the usage from the metrics API and the latest warning of
/// each pod from the events. It loads both while the page shows, as the Electron list does in the
/// effect of `Pods` and through its dependent event store.
@MainActor
@Observable
final class PodsPageModel {
  /// The metrics by `namespace/name`. A sort key reads them from any thread.
  nonisolated let metricsIndex = PodMetricsIndex()
  /// Counts the changes of the metrics, so that a page that reads it shows them.
  private(set) var metricsVersion = 0
  private(set) var warnings: [String: String] = [:]
  /// The seconds between two loads of the metrics.
  static let refreshSeconds = 10

  @ObservationIgnored private var isForbiddenInCluster = false

  // MARK: Reading

  func usage(of pod: Pod) -> PodUsage {
    _ = metricsVersion
    return metricsIndex.usage(of: pod)
  }

  /// The message of the latest warning event of a pod, if it has issues (`PodWarningCell`).
  func warning(of pod: Pod) -> String? {
    pod.hasIssues ? warnings[pod.id] : nil
  }

  nonisolated static func key(_ pod: Pod) -> String { "\(pod.namespace ?? "")/\(pod.name)" }

  /// `getPodKubeMetrics`: the usage of the containers of the pod added up; a container with no metric
  /// counts as none. `NaN` without metrics for the pod.
  nonisolated static func usage(of pod: Pod, metrics: PodMetrics?) -> PodUsage {
    guard let metrics, let containers = metrics.containers else { return .unknown }
    var cpu = 0.0
    var memory = 0.0
    for container in pod.containers {
      let usage = containers.first { $0.name == container.name }?.usage
      cpu += KubeQuantity.cpuCores(usage?.cpu.flatMap { $0.isEmpty ? nil : $0 } ?? "0") ?? 0
      memory += KubeQuantity.bytes(usage?.memory.flatMap { $0.isEmpty ? nil : $0 } ?? "0") ?? .nan
    }
    return PodUsage(cpu: cpu, memory: memory)
  }

  /// `getLatestWarningEvent` per pod: the warning with the latest `lastTimestamp` (the creation time
  /// without one); the first of equal times wins. Keyed by the uid of the involved object.
  static func latestWarnings(in events: [KubeEvent]) -> [String: String] {
    var latest: [String: (time: Double, message: String)] = [:]
    for event in events where event.type == "Warning" {
      guard let uid = event.involvedObject?.uid else { continue }
      let time = ResourceSort.milliseconds(event.lastTimestamp) ?? ResourceSort.creation(event)
      if let known = latest[uid], known.time >= time { continue }
      latest[uid] = (time, event.message ?? "")
    }
    return latest.mapValues(\.message)
  }

  // MARK: Loading

  /// Loads the events and follows them until the task ends.
  func runEvents(session: ClusterSession) async {
    let watch = session.stores.watch(session.events)
    defer { watch.cancel() }
    for await snapshot in await session.events.updates() {
      warnings = Self.latestWarnings(in: snapshot.items)
    }
  }

  /// Loads the metrics now and again after each period, until the task ends. The next load starts when
  /// the previous one has ended.
  func runMetrics(session: ClusterSession) async {
    while !Task.isCancelled {
      await loadMetrics(session: session)
      let seconds = refreshSeconds(session: session)
      try? await Task.sleep(for: .seconds(seconds))
    }
  }

  func refreshSeconds(session: ClusterSession) -> Int {
    loadsPerNamespace(session)
      ? max(Self.refreshSeconds, session.selection.contextNamespaces.count) : Self.refreshSeconds
  }

  private func isLoadingAll(_ session: ClusterSession) -> Bool {
    let selection = session.selection
    return selection.areAllSelectedImplicitly || Set(selection.contextNamespaces) == Set(selection.allNamespaces)
  }

  /// A user who may read the metrics of some namespaces only gets them for each selected namespace.
  private func loadsPerNamespace(_ session: ClusterSession) -> Bool {
    isForbiddenInCluster && !isLoadingAll(session)
  }

  /// `loadKubeMetrics`.
  func loadMetrics(session: ClusterSession) async {
    let client = session.client
    if !loadsPerNamespace(session) {
      do {
        let list = try await client.list(PodMetrics.self, resource: PodMetrics.resource)
        replace(list.items)
        return
      } catch {
        if Task.isCancelled { return }
        guard let status = (error as? KubeError)?.code, status == 403, !isLoadingAll(session) else { return }
        isForbiddenInCluster = true
      }
    }
    var all: [PodMetrics] = []
    var anyLoaded = false
    for namespace in session.selection.contextNamespaces {
      if let list = try? await client.list(PodMetrics.self, resource: PodMetrics.resource, namespace: namespace) {
        all.append(contentsOf: list.items)
        anyLoaded = true
      }
    }
    if anyLoaded { replace(all) }
  }

  func replace(_ items: [PodMetrics]) {
    metricsIndex.replace(items)
    metricsVersion += 1
  }
}

/// The metrics of the pods by `namespace/name`, safe to read from a sort key.
final class PodMetricsIndex: Sendable {
  private let metrics = Mutex<[String: PodMetrics]>([:])

  func replace(_ items: [PodMetrics]) {
    var map: [String: PodMetrics] = [:]
    for item in items { map["\(item.namespace ?? "")/\(item.name)"] = item }
    metrics.withLock { $0 = map }
  }

  func usage(of pod: Pod) -> PodUsage {
    let found = metrics.withLock { $0[PodsPageModel.key(pod)] }
    return PodsPageModel.usage(of: pod, metrics: found)
  }
}
