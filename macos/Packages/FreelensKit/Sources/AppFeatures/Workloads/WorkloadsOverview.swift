/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Charts
import DesignSystem
import Foundation
import KubeKit
import Observation
import SidecarClient
import SwiftUI

/// How a status counts for the card of its workload.
enum WorkloadStatusHealth: Sendable, Equatable {
  case healthy
  case neutral
  case failing
}

/// One status of a workload kind in the overview: "Running: 3".
struct WorkloadStatusEntry: Equatable, Sendable {
  var label: String
  var count: Int
  var tone: StatusTone
  var health: WorkloadStatusHealth
}

/// One card of the overview: a kind of workload, how many there are and what state they are in.
struct WorkloadStatusSummary: Identifiable, Equatable, Sendable {
  var title: String
  /// The page of the kind, which the card opens.
  var path: String
  var total: Int
  var statuses: [WorkloadStatusEntry]
  var id: String { title }
}

/// What the overview counts (`WorkloadsOverview`, `overview-statuses` and the workloads of
/// `workloads-overview`).
enum WorkloadOverviewLogic {
  /// The statuses of `statusBackgroundColorMapping`, in the order of the bar: healthy first, then
  /// waiting, then broken.
  private static let order = [
    "running", "scheduled", "succeeded", "complete", "pending", "suspended", "terminating", "finalizing",
    "terminated", "unknown", "failed", "evicted",
  ]

  static func tone(of status: String) -> StatusTone? {
    switch status {
    case "running", "scheduled": .ok
    case "pending", "suspended": .warning
    case "evicted", "failed": .error
    case "succeeded", "complete": .success
    case "terminating", "finalizing", "terminated": .terminated
    case "unknown": .vague
    default: nil
    }
  }

  static func health(of status: String) -> WorkloadStatusHealth {
    switch status {
    case "running", "scheduled", "succeeded", "complete": .healthy
    case "failed", "evicted": .failing
    default: .neutral
    }
  }

  /// `toStatusCardStatuses`: the statuses that have items and that the overview knows, by name in
  /// any case, in the order of the bar. The label has a capital.
  static func entries(_ counts: [(status: String, count: Int)]) -> [WorkloadStatusEntry] {
    var sums: [String: Int] = [:]
    for (status, count) in counts where count > 0 {
      let name = status.lowercased()
      if tone(of: name) != nil { sums[name, default: 0] += count }
    }
    return order.compactMap { name in
      guard let count = sums[name], let tone = tone(of: name) else { return nil }
      return WorkloadStatusEntry(
        label: name.prefix(1).uppercased() + name.dropFirst(), count: count, tone: tone, health: health(of: name))
    }
  }

  /// The text of a card that has no items (`noneText`), by how many namespaces the overview counts.
  static func emptyText(namespaceCount: Int, selectedAll: Bool) -> String {
    if selectedAll || namespaceCount == 0 { return "None in any namespace" }
    return namespaceCount == 1 ? "None in this namespace" : "None in these namespaces"
  }

  /// A deployment, daemon set, stateful set or replica set is failed when a pod failed, else pending
  /// when one is pending, else running.
  private static func rolledUp<T: KubeModel>(_ owners: [T], pods: (T) -> [Pod]) -> [(status: String, count: Int)] {
    var counts = [WorkloadPodRollup.running: 0, .failed: 0, .pending: 0]
    for owner in owners { counts[WorkloadLogic.rollup(of: pods(owner)), default: 0] += 1 }
    return [("running", counts[.running] ?? 0), ("failed", counts[.failed] ?? 0), ("pending", counts[.pending] ?? 0)]
  }

  /// `getStatuses` of the job store: failed, pending, running or else succeeded, by the pods.
  private static func jobStatuses(_ jobs: [Job], pods: [Pod]) -> [(status: String, count: Int)] {
    var counts = ["succeeded": 0, "running": 0, "failed": 0, "pending": 0]
    for job in jobs {
      let phases = Set(WorkloadLogic.pods(ownedBy: job.id, in: pods).map(\.phase))
      if phases.contains(.failed) {
        counts["failed", default: 0] += 1
      } else if phases.contains(.pending) {
        counts["pending", default: 0] += 1
      } else if phases.contains(.running) {
        counts["running", default: 0] += 1
      } else {
        counts["succeeded", default: 0] += 1
      }
    }
    return counts.map { ($0.key, $0.value) }
  }

  /// The cards in their order: pods, deployments, daemon sets, stateful sets, replica sets, jobs and
  /// cron jobs. A kind the user may not list is left out (`shouldShowResource`).
  static func summaries(
    pods: [Pod], deployments: [Deployment], daemonSets: [DaemonSet], statefulSets: [StatefulSet],
    replicaSets: [ReplicaSet], jobs: [Job], cronJobs: [CronJob], shows: (_ apiName: String, _ group: String) -> Bool
  ) -> [WorkloadStatusSummary] {
    var cards: [WorkloadStatusSummary] = []
    func add(
      _ title: String, _ path: String, _ apiName: String, _ group: String, _ total: Int,
      _ counts: () -> [(status: String, count: Int)]
    ) {
      guard shows(apiName, group) else { return }
      cards.append(WorkloadStatusSummary(title: title, path: path, total: total, statuses: entries(counts())))
    }
    add("Pods", "/pods", "pods", "", pods.count) {
      WorkloadLogic.statusCounts(of: pods).sorted { $0.status > $1.status }
    }
    add("Deployments", "/deployments", "deployments", "apps", deployments.count) {
      rolledUp(deployments) { WorkloadLogic.pods(of: $0, in: pods) }
    }
    add("DaemonSets", "/daemonsets", "daemonsets", "apps", daemonSets.count) {
      rolledUp(daemonSets) { WorkloadLogic.pods(ownedBy: $0.id, in: pods) }
    }
    add("StatefulSets", "/statefulsets", "statefulsets", "apps", statefulSets.count) {
      rolledUp(statefulSets) { WorkloadLogic.pods(ownedBy: $0.id, in: pods) }
    }
    add("ReplicaSets", "/replicasets", "replicasets", "apps", replicaSets.count) {
      rolledUp(replicaSets) { WorkloadLogic.pods(ownedBy: $0.id, in: pods) }
    }
    add("Jobs", "/jobs", "jobs", "batch", jobs.count) { jobStatuses(jobs, pods: pods) }
    add("CronJobs", "/cronjobs", "cronjobs", "batch", cronJobs.count) {
      let suspended = cronJobs.filter { $0.spec?.suspend ?? false }.count
      return [("scheduled", cronJobs.count - suspended), ("suspended", suspended)]
    }
    return cards
  }
}

/// The page at `/workloads`: a card or a ring per kind of workload, then the latest events
/// (`WorkloadsOverview`).
struct WorkloadsOverviewPage: View {
  let context: ResourceContext
  @State private var model = WorkloadsOverviewModel()

  var body: some View {
    let session = context.session
    let state = context.frame.state(of: context.clusterId)
    let filter = session.selection.filter
    let summaries = model.summaries(filter: filter) { state.shows(apiName: $0, group: $1) }
    ScrollView {
      VStack(alignment: .leading, spacing: 16) {
        HStack(spacing: 8) {
          Text("Overview").font(.title2.weight(.semibold)).accessibilityAddTraits(.isHeader)
          if !model.loadErrors.isEmpty {
            Label("Load errors", systemImage: "exclamationmark.triangle.fill")
              .labelStyle(.iconOnly)
              .foregroundStyle(StatusTone.warning.text)
              .help(model.loadErrors.joined(separator: "\n"))
              .accessibilityLabel("Load errors")
              .accessibilityValue(model.loadErrors.joined(separator: ", "))
          }
        }
        if isCards {
          WorkloadStatusCards(summaries: summaries, context: context, filter: filter)
        } else {
          WorkloadStatusRings(summaries: summaries, context: context, filter: filter)
        }
        if state.shows(apiName: "events") {
          WorkloadEventsSection(events: model.events(filter: filter), context: context)
        }
      }
      .padding(16)
      .frame(maxWidth: .infinity, alignment: .leading)
    }
    .toolbar {
      ToolbarItem { NamespaceSelectorView(selection: session.selection) }
    }
    .task(id: context.clusterId) { await model.run(session: session) }
    .accessibilityIdentifier("page-for-workloads-overview")
  }

  private var isCards: Bool {
    context.resources.preferences.preferences?["overviewStyle"]?.stringValue == "cards"
  }
}

/// The objects the overview counts, kept current by the watches of their stores.
@MainActor
@Observable
final class WorkloadsOverviewModel {
  let pods = WorkloadWatchedObjects<Pod>()
  let deployments = WorkloadWatchedObjects<Deployment>()
  let daemonSets = WorkloadWatchedObjects<DaemonSet>()
  let statefulSets = WorkloadWatchedObjects<StatefulSet>()
  let replicaSets = WorkloadWatchedObjects<ReplicaSet>()
  let jobs = WorkloadWatchedObjects<Job>()
  let cronJobs = WorkloadWatchedObjects<CronJob>()
  let eventObjects = WorkloadWatchedObjects<KubeEvent>()

  var loadErrors: [String] {
    pods.loadErrors + deployments.loadErrors + daemonSets.loadErrors + statefulSets.loadErrors
      + replicaSets.loadErrors + jobs.loadErrors + cronJobs.loadErrors + eventObjects.loadErrors
  }

  /// Watches the stores of the workloads and of the events until the task ends.
  func run(session: ClusterSession) async {
    async let a: Void = pods.run(store: session.pods, session: session)
    async let b: Void = deployments.run(store: DeploymentsResources.kind.store(in: session), session: session)
    async let c: Void = daemonSets.run(store: DaemonSetsResources.kind.store(in: session), session: session)
    async let d: Void = statefulSets.run(store: StatefulSetsResources.kind.store(in: session), session: session)
    async let e: Void = replicaSets.run(store: ReplicaSetsResources.kind.store(in: session), session: session)
    async let f: Void = jobs.run(store: JobsResources.kind.store(in: session), session: session)
    async let g: Void = cronJobs.run(store: CronJobsResources.kind.store(in: session), session: session)
    async let h: Void = eventObjects.run(store: session.events, session: session)
    _ = await (a, b, c, d, e, f, g, h)
  }

  /// The cards, counting the objects of the selected namespaces.
  func summaries(filter: NamespaceFilter, shows: (String, String) -> Bool) -> [WorkloadStatusSummary] {
    WorkloadOverviewLogic.summaries(
      pods: filter.filter(pods.items), deployments: filter.filter(deployments.items),
      daemonSets: filter.filter(daemonSets.items), statefulSets: filter.filter(statefulSets.items),
      replicaSets: filter.filter(replicaSets.items), jobs: filter.filter(jobs.items),
      cronJobs: filter.filter(cronJobs.items), shows: shows)
  }

  /// The events of the selected namespaces, the newest first as the store keeps them.
  func events(filter: NamespaceFilter) -> [KubeEvent] {
    filter.filter(eventObjects.items)
  }
}

// MARK: Cards

private func emptyText(_ filter: NamespaceFilter) -> String {
  WorkloadOverviewLogic.emptyText(namespaceCount: filter.selectedNamespaces.count, selectedAll: filter.hasSelectedAll)
}

/// The cards of the overview, one per kind (`WorkloadStatusCards`).
struct WorkloadStatusCards: View {
  let summaries: [WorkloadStatusSummary]
  let context: ResourceContext
  let filter: NamespaceFilter

  var body: some View {
    LazyVGrid(columns: [GridItem(.adaptive(minimum: 200), spacing: 12, alignment: .top)], spacing: 12) {
      ForEach(summaries) { summary in
        Button {
          context.navigate(toPage: summary.path)
        } label: {
          WorkloadStatusCard(summary: summary, emptyText: emptyText(filter))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("workload-status-card-\(summary.title.lowercased())")
      }
    }
  }
}

struct WorkloadStatusCard: View {
  let summary: WorkloadStatusSummary
  let emptyText: String

  var body: some View {
    let counted = summary.statuses.reduce(0) { $0 + $1.count }
    VStack(alignment: .leading, spacing: 8) {
      HStack(alignment: .firstTextBaseline) {
        Text(summary.title).font(.headline)
        Spacer()
        Text(String(summary.total)).font(.title2.monospacedDigit())
      }
      if summary.statuses.isEmpty {
        Text(summary.total > 0 ? "No status reported" : emptyText).foregroundStyle(.secondary)
      } else {
        GeometryReader { proxy in
          HStack(spacing: 1) {
            ForEach(summary.statuses, id: \.label) { entry in
              Rectangle()
                .fill(entry.tone.fill)
                .frame(width: max(2, proxy.size.width * CGFloat(entry.count) / CGFloat(max(counted, 1))))
            }
          }
          .clipShape(Capsule())
        }
        .frame(height: 8)
        .accessibilityHidden(true)
        ForEach(summary.statuses, id: \.label) { entry in
          HStack(spacing: 6) {
            Circle().fill(entry.tone.fill).frame(width: 8, height: 8).accessibilityHidden(true)
            Text(entry.label)
            Spacer()
            Text("\(entry.count)").monospacedDigit()
            Text(Self.percent(entry.count, of: counted)).foregroundStyle(.secondary).monospacedDigit()
          }
          .font(.callout)
          .accessibilityElement(children: .combine)
        }
      }
    }
    .padding(12)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
  }

  static func percent(_ value: Int, of total: Int) -> String {
    total > 0 ? "\(Int((Double(value) / Double(total) * 100).rounded()))%" : "—"
  }
}

/// The rings of the overview, one per kind (`StatusChart`).
struct WorkloadStatusRings: View {
  let summaries: [WorkloadStatusSummary]
  let context: ResourceContext
  let filter: NamespaceFilter

  var body: some View {
    LazyVGrid(columns: [GridItem(.adaptive(minimum: 220), spacing: 12, alignment: .top)], spacing: 12) {
      ForEach(summaries) { summary in
        Button {
          context.navigate(toPage: summary.path)
        } label: {
          WorkloadStatusRing(summary: summary, emptyText: emptyText(filter))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("workload-overview-status-chart-\(summary.title.lowercased())")
      }
    }
  }
}

struct WorkloadStatusRing: View {
  let summary: WorkloadStatusSummary
  let emptyText: String

  var body: some View {
    let counted = summary.statuses.reduce(0) { $0 + $1.count }
    VStack(spacing: 8) {
      Text(summary.title).font(.headline)
      if summary.statuses.isEmpty {
        Text(summary.total > 0 ? "No status reported" : emptyText)
          .foregroundStyle(.secondary)
          .frame(height: 120)
      } else {
        Chart(summary.statuses, id: \.label) { entry in
          SectorMark(angle: .value("Count", entry.count), innerRadius: .ratio(0.6), angularInset: 1)
            .foregroundStyle(entry.tone.fill)
        }
        .chartLegend(.hidden)
        .frame(height: 120)
        .overlay { Text(String(summary.total)).font(.title2.monospacedDigit()) }
        .accessibilityHidden(true)
        ForEach(summary.statuses, id: \.label) { entry in
          HStack(spacing: 6) {
            Circle().fill(entry.tone.fill).frame(width: 8, height: 8).accessibilityHidden(true)
            Text(entry.label)
            Spacer()
            Text("\(entry.count)").monospacedDigit()
            Text(WorkloadStatusCard.percent(entry.count, of: counted)).foregroundStyle(.secondary).monospacedDigit()
          }
          .font(.callout)
          .accessibilityElement(children: .combine)
        }
      }
    }
    .padding(12)
    .frame(maxWidth: .infinity)
    .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
  }
}

// MARK: Events

/// The latest ten events below the cards (`WorkloadEvents`, the `Events` list in its compact form).
struct WorkloadEventsSection: View {
  static let limit = 10
  let events: [KubeEvent]
  let context: ResourceContext

  var body: some View {
    let shown = Array(events.prefix(Self.limit))
    VStack(alignment: .leading, spacing: 8) {
      HStack(spacing: 6) {
        Text("Events").font(.headline)
        if shown.count != events.count {
          Text("(\(shown.count) of")
          Button(String(events.count)) { context.navigate(toPage: EventsResources.path) }.buttonStyle(.link)
          Text(")")
        }
      }
      let columns = EventsResources.columns(context)
      Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 6) {
        GridRow {
          ForEach(columns, id: \.id) { column in Text(column.title).foregroundStyle(.secondary) }
        }
        Divider()
        ForEach(shown, id: \.id) { event in
          GridRow {
            ForEach(columns, id: \.id) { column in column.content(event) }
          }
        }
      }
      if shown.isEmpty {
        Text("No events found").foregroundStyle(.secondary)
      }
    }
  }
}
