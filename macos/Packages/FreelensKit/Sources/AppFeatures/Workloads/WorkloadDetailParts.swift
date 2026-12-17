/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import DesignSystem
import Foundation
import KubeKit
import Observation
import SidecarClient
import SwiftUI

/// The objects of a store, kept current while a view that needs them shows.
@MainActor
@Observable
final class WorkloadWatchedObjects<T: KubeModel> {
  private(set) var items: [T] = []
  private(set) var isLoaded = false
  private(set) var watch: ResourceWatch?

  /// Why the loads of the store failed.
  var loadErrors: [String] { watch?.loadErrors ?? [] }

  /// Watches the store until the task ends (`subscribeStores`).
  func run(store: KubeObjectStore<T>, session: ClusterSession) async {
    let watch = session.stores.watch(store)
    self.watch = watch
    defer {
      watch.cancel()
      self.watch = nil
    }
    for await snapshot in await store.updates() {
      items = snapshot.items
      isLoaded = snapshot.isLoaded
    }
  }
}

/// Gives a view the pods of a workload, from the store of the pods, which it keeps current.
struct WorkloadChildPods<Content: View>: View {
  let context: ResourceContext
  let id: String
  let select: ([Pod]) -> [Pod]
  @ViewBuilder let content: (_ pods: [Pod], _ isLoaded: Bool) -> Content
  @State private var watched = WorkloadWatchedObjects<Pod>()

  var body: some View {
    content(select(watched.items), watched.isLoaded)
      .task(id: id) { await watched.run(store: context.session.pods, session: context.session) }
  }
}

// MARK: Rows

/// A row of text lines, such as the images of a workload.
struct WorkloadLinesRow: View {
  let name: String
  let lines: [String]

  var body: some View {
    if !lines.isEmpty {
      DetailRow(name) {
        VStack(alignment: .leading, spacing: 2) {
          ForEach(Array(lines.enumerated()), id: \.offset) { _, line in Text(line) }
        }
      }
    }
  }
}

/// A row with a label and a Show / Hide button that opens more below it (`DrawerParamToggler`).
struct WorkloadToggleRow<Content: View>: View {
  let name: String
  let label: String
  @ViewBuilder let content: Content
  @State private var isExpanded = false

  var body: some View {
    VStack(alignment: .leading, spacing: 4) {
      DetailRow(name) {
        HStack(spacing: 8) {
          Text(label)
          Button {
            isExpanded.toggle()
          } label: {
            HStack(spacing: 2) {
              Text(isExpanded ? "Hide" : "Show")
              Image(systemName: isExpanded ? "chevron.up" : "chevron.down").imageScale(.small)
            }
          }
          .buttonStyle(.link)
          .accessibilityLabel(name)
          .accessibilityValue(isExpanded ? "Shown" : "Hidden")
        }
      }
      if isExpanded { content }
    }
  }
}

/// The tolerations of a workload, as a count that opens a table (`PodDetailsTolerations`).
struct WorkloadTolerationsRow: View {
  let tolerations: [Toleration]
  @State private var sortBy: WorkloadTolerationColumn?

  var body: some View {
    if !tolerations.isEmpty {
      WorkloadToggleRow(name: "Tolerations", label: String(tolerations.count)) {
        Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 4) {
          GridRow {
            ForEach(WorkloadTolerationColumn.allCases, id: \.self) { column in
              Button(column.title) { sortBy = sortBy == column ? nil : column }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .accessibilityAddTraits(sortBy == column ? .isSelected : [])
            }
          }
          Divider()
          ForEach(Array(WorkloadTolerationColumn.sorted(tolerations, by: sortBy).enumerated()), id: \.offset) {
            _, item in
            GridRow {
              Text(item.key ?? "")
              Text(item.operator ?? "")
              Text(item.value ?? "")
              Text(item.effect ?? "")
              Text(item.tolerationSeconds.map(String.init) ?? "")
            }
            .textSelection(.enabled)
          }
        }
        .padding(.vertical, 4)
      }
    }
  }
}

/// The columns of the tolerations table, and which of them sort (`PodTolerations`).
enum WorkloadTolerationColumn: CaseIterable {
  case key, `operator`, value, effect, seconds

  var title: String {
    switch self {
    case .key: "Key"
    case .operator: "Operator"
    case .value: "Value"
    case .effect: "Effect"
    case .seconds: "Seconds"
    }
  }

  /// The tolerations ordered by a column; `nil` and `value`, which Electron does not sort by, keep their order.
  static func sorted(_ tolerations: [Toleration], by column: WorkloadTolerationColumn?) -> [Toleration] {
    let key: (Toleration) -> SortKey
    switch column {
    case .key: key = { .optional($0.key) }
    case .operator: key = { .optional($0.operator) }
    case .effect: key = { .optional($0.effect) }
    case .seconds: key = { $0.tolerationSeconds.map { .number(Double($0)) } ?? .none }
    case .value, nil: return tolerations
    }
    return ListSorting.sorted(tolerations, by: key, direction: .asc)
  }
}

/// The affinities of a workload, as a count that opens their YAML (`PodDetailsAffinities`).
struct WorkloadAffinitiesRow: View {
  let template: PodTemplateSpec?

  var body: some View {
    if let count = template?.affinityNumber, count > 0, let affinity = template?.spec?.affinity {
      DetailRow("Affinities") {
        ResourceYAMLToggle(label: String(count), text: KubeYAML.dump(affinity))
      }
    }
  }
}

/// The count of the pods of each status (`PodDetailsStatuses`).
struct WorkloadPodStatusRow: View {
  let pods: [Pod]

  var body: some View {
    DetailRow("Pod Status") {
      if pods.isEmpty {
        Text("")
      } else {
        HStack(spacing: 12) {
          ForEach(WorkloadLogic.statusCounts(of: pods), id: \.status) { entry in
            Text("\(entry.status): \(entry.count)")
              .foregroundStyle(
                WorkloadTone.tone(ofStatus: entry.status).map { AnyShapeStyle($0.text) } ?? AnyShapeStyle(.primary))
          }
        }
      }
    }
  }
}

enum WorkloadTone {
  /// The color of a pod status in text.
  static func tone(ofStatus status: String) -> StatusTone? {
    switch BrickState(statusName: status) {
    case .running: .ok
    case .pending, .waiting: .warning
    case .succeeded, .completed: .success
    case .failed, .evicted, .error, .crashLoopBackOff: .error
    case .terminating, .finalizing, .terminated: .terminated
    default: nil
    }
  }
}

/// The conditions of an object as badges, the latest first (`KubeObjectConditionsDrawer`).
struct WorkloadConditionsRow: View {
  let conditions: [KubeCondition]

  var body: some View {
    if !conditions.isEmpty {
      DetailRow("Conditions") {
        FlowLayout(spacing: 4) {
          ForEach(Array(WorkloadLogic.sortedConditions(conditions).enumerated()), id: \.offset) { _, condition in
            Badge(condition.type, tone: WorkloadLogic.isFailing(condition) ? .error : nil)
              .opacity(condition.status == "False" ? 0.5 : 1)
              .help(WorkloadLogic.conditionLines(condition).joined(separator: "\n"))
          }
        }
      }
    }
  }
}

/// The conditions in a column of a list (`KubeObjectConditionsList`).
struct WorkloadConditionsCell: View {
  let conditions: [KubeCondition]

  var body: some View {
    HStack(spacing: 6) {
      ForEach(Array(WorkloadLogic.listedConditions(conditions).enumerated()), id: \.offset) { _, entry in
        Text(entry.name)
          .lineLimit(1)
          .foregroundStyle(
            WorkloadLogic.isFailing(entry.condition) ? AnyShapeStyle(StatusTone.error.text) : AnyShapeStyle(.primary)
          )
          .help(WorkloadLogic.conditionLines(entry.condition).joined(separator: "\n"))
      }
    }
  }
}

/// A list of badges in a column (the node selector, the selector).
struct WorkloadBadgesCell: View {
  let labels: [String]

  var body: some View {
    HStack(spacing: 4) {
      ForEach(Array(labels.enumerated()), id: \.offset) { _, label in
        Badge(label, size: .small, isExpandable: false)
          .help(label)
      }
    }
  }
}

// MARK: Pods of a workload

/// The pods of a workload in a table below its details (`PodDetailsList`). It waits for the pods,
/// and shows nothing when the workload has none.
struct WorkloadPodsSection: View {
  let pods: [Pod]
  let isLoaded: Bool
  let context: ResourceContext
  /// The kind of the object the pods belong to; a node's own list leaves out the node column.
  var ownerKind: String = ""
  /// The usage of the pods from the metrics API, loaded by the pod list model while the section shows.
  @State private var model = PodsPageModel()
  @State private var sort: WorkloadPodColumn = .cpu
  @State private var direction: SortDirection = .desc

  var body: some View {
    if !isLoaded {
      ProgressView().frame(maxWidth: .infinity).accessibilityLabel("Loading")
    } else if !pods.isEmpty {
      DetailSectionTitle("Pods")
      Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 6) {
        GridRow {
          ForEach(columns, id: \.self) { column in
            Button(column.title) { choose(column) }
              .buttonStyle(.plain)
              .foregroundStyle(.secondary)
              .disabled(!column.isSortable)
              .accessibilityAddTraits(sort == column ? .isSelected : [])
          }
        }
        Divider()
        ForEach(
          WorkloadPodColumn.sorted(pods, by: sort, direction: direction, index: model.metricsIndex), id: \.id
        ) { pod in
          GridRow {
            ResourceCells.link(
              pod.name, to: context.link(kind: "Pod", apiVersion: "v1", name: pod.name, namespace: pod.namespace),
              context: context)
            if ownerKind != "Node" {
              ResourceCells.link(
                pod.nodeName ?? "", to: context.link(kind: "Node", apiVersion: "v1", name: pod.nodeName),
                context: context)
            }
            ResourceCells.link(
              pod.namespace ?? "", to: context.link(kind: "Namespace", apiVersion: "v1", name: pod.namespace),
              context: context)
            Text("\(pod.runningContainers.count) / \(pod.containers.count)")
            ResourceCells.text(WorkloadPodColumn.ports(of: pod).label)
              .help(WorkloadPodColumn.ports(of: pod).tooltip)
            Text(PodDisplay.cpuText(model.usage(of: pod).cpu)).monospacedDigit()
            Text(PodDisplay.memoryText(model.usage(of: pod).memory)).monospacedDigit()
            ResourceCells.status(
              pod.statusMessage, tone: WorkloadTone.tone(ofStatus: pod.statusMessage))
          }
        }
      }
      .padding(.vertical, 4)
      .task(id: context.clusterId) { await model.runMetrics(session: context.session) }
    }
  }

  /// A new column starts in its natural order, the usage columns with the largest first; the same
  /// column again reverses it.
  private func choose(_ column: WorkloadPodColumn) {
    if column == sort {
      direction = direction == .asc ? .desc : .asc
    } else {
      sort = column
      direction = column.isUsage ? .desc : .asc
    }
  }

  private var columns: [WorkloadPodColumn] {
    WorkloadPodColumn.allCases.filter { ownerKind != "Node" || $0 != .node }
  }
}

/// The columns of the table of pods and their order. The CPU and memory columns come from the
/// metrics index of the pod list.
enum WorkloadPodColumn: CaseIterable {
  case name, node, namespace, ready, ports, cpu, memory, status

  var title: String {
    switch self {
    case .name: "Name"
    case .node: "Node"
    case .namespace: "Namespace"
    case .ready: "Ready"
    case .ports: "Ports"
    case .cpu: "CPU"
    case .memory: "Memory"
    case .status: "Status"
    }
  }

  var isUsage: Bool { self == .cpu || self == .memory }

  var isSortable: Bool { self == .name || self == .node || self == .namespace || isUsage }

  /// The pods in the order of a column. The usage of a pod without metrics sorts as 0, as in Electron.
  static func sorted(
    _ pods: [Pod], by column: WorkloadPodColumn, direction: SortDirection = .asc,
    index: PodMetricsIndex = PodMetricsIndex()
  ) -> [Pod] {
    let key: (Pod) -> SortKey
    switch column {
    case .cpu: key = { .number(PodsPageModel.sortValue(index.usage(of: $0).cpu)) }
    case .memory: key = { .number(PodsPageModel.sortValue(index.usage(of: $0).memory)) }
    case .name: key = { .text($0.name) }
    case .node: key = { .optional($0.nodeName) }
    case .namespace: key = { .text($0.namespace ?? "") }
    default: return pods
    }
    return ListSorting.sorted(pods, by: key, direction: direction)
  }

  /// `PodPortsCell`: the numbers of the ports, and their names and protocols as the tooltip.
  static func ports(of pod: Pod) -> (label: String, tooltip: String) {
    let ports = pod.containers.flatMap { $0.ports ?? [] }
    if ports.isEmpty { return ("-", "-") }
    return (
      ports.map { String($0.containerPort) }.joined(separator: ", "),
      ports.map { "\($0.name.map { "\($0):" } ?? "")\($0.containerPort)/\($0.protocolName ?? "TCP")" }.joined(
        separator: ", ")
    )
  }
}
