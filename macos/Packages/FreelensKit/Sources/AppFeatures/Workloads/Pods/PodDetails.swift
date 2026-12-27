/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import DesignSystem
import Foundation
import KubeKit
import SwiftUI

/// What the details of a pod show besides the metadata and the events (`PodDetails`).
enum PodDetailsContent {
  /// `defaultConditionTypePriorities`.
  static let conditionPriorities: [String: Int] = [
    "PodScheduled": 1, "PodReadyToStartContainers": 2, "ContainersReady": 3, "ArtifactInStorage": 3,
    "Released": 3, "Initialized": 4, "Ready": 5, "Synced": 6,
  ]

  /// `sortConditions`: the latest transition first, then the higher priority.
  static func sorted(_ conditions: [KubeCondition]) -> [KubeCondition] {
    conditions.enumerated().sorted { left, right in
      let leftTime = ResourceDates.unixSeconds(left.element.lastTransitionTime)
      let rightTime = ResourceDates.unixSeconds(right.element.lastTransitionTime)
      if leftTime != rightTime { return leftTime > rightTime }
      let leftPriority = conditionPriorities[left.element.type] ?? 0
      let rightPriority = conditionPriorities[right.element.type] ?? 0
      if leftPriority != rightPriority { return leftPriority > rightPriority }
      return left.offset < right.offset
    }.map(\.element)
  }

  /// `getTooltip` of a condition: each field, by name.
  static func tooltip(_ condition: KubeCondition) -> String {
    let fields: [(String, String?)] = [
      ("LastHeartbeatTime", condition.lastHeartbeatTime), ("LastProbeTime", condition.lastProbeTime),
      ("LastTransitionTime", condition.lastTransitionTime), ("Message", condition.message),
      ("Reason", condition.reason), ("Status", condition.status), ("Type", condition.type),
    ]
    return fields.compactMap { name, value in
      value.map { "\(name): \(ResourceTime.parse($0) != nil ? ResourceTimestampText.text($0, now: .now) : $0)" }
    }.joined(separator: "\n")
  }

  /// `getClassName`: a condition that is false or unknown shows as an error.
  static func tone(_ condition: KubeCondition) -> StatusTone? {
    condition.status == "False" || condition.status == "Unknown" ? .error : nil
  }

  /// `key=value` of the requests or limits, in the order of the keys.
  static func resourceStrings(_ map: [String: String]?) -> [String] {
    JSKeyOrder.entries(map ?? [:]).map { "\($0.key)=\($0.value)" }
  }

  /// The IPs of a pod, or its single IP when the list is empty.
  static func addresses(_ list: [String], _ single: String?) -> [String] {
    if !list.isEmpty { return list }
    if let single, !single.isEmpty { return [single] }
    return []
  }

  /// `formatDuration((seconds ?? 30) * 1000, false)`.
  static func terminationGracePeriod(_ pod: Pod) -> String {
    KubeDuration.format(milliseconds: Double(pod.spec?.terminationGracePeriodSeconds ?? 30) * 1000, compact: false)
  }
}

/// The details of a pod, after its metadata.
struct PodDetailsSection: View {
  let pod: Pod
  let context: ResourceContext

  var body: some View {
    let spec = pod.spec
    let schedulerName = spec?.schedulerName ?? ""
    let hostIPs = PodDetailsContent.addresses(pod.hostIPs, pod.status?.hostIP)
    let podIPs = PodDetailsContent.addresses(pod.ips, pod.status?.podIP)
    let requests = PodDetailsContent.resourceStrings(spec?.resources?.requests)
    let limits = PodDetailsContent.resourceStrings(spec?.resources?.limits)

    DetailRow("Status") {
      Text(pod.statusMessage)
        .foregroundStyle(PodDisplay.tone(forStatus: pod.statusMessage).map { AnyShapeStyle($0.text) } ?? AnyShapeStyle(.primary))
    }
    .podDebugSheet()
    if !schedulerName.isEmpty, schedulerName != "default-scheduler" {
      DetailRow("Scheduler", value: schedulerName)
    }
    if let node = pod.nodeName, !node.isEmpty {
      DetailRow("Node") {
        ResourceCells.link(node, to: PodsResources.nodeLink(pod, context: context), context: context)
      }
    }
    DetailLabelsRow("Host IPs", labels: hostIPs)
    DetailLabelsRow("Pod IPs", labels: podIPs)
    if !pod.serviceAccountName.isEmpty {
      DetailRow("Service Account") {
        ResourceCells.link(
          pod.serviceAccountName,
          to: context.link(
            kind: "ServiceAccount", apiVersion: "v1", name: pod.serviceAccountName, namespace: pod.namespace),
          context: context)
      }
    }
    if !pod.priorityClassName.isEmpty {
      DetailRow("Priority Class") {
        ResourceCells.link(
          pod.priorityClassName,
          to: context.link(kind: "PriorityClass", apiVersion: "scheduling.k8s.io/v1", name: pod.priorityClassName),
          context: context)
      }
    }
    DetailRow("QoS Class", value: pod.qosClass)
    if !pod.runtimeClassName.isEmpty {
      DetailRow("Runtime Class") {
        ResourceCells.link(
          pod.runtimeClassName,
          to: context.link(kind: "RuntimeClass", apiVersion: "node.k8s.io/v1", name: pod.runtimeClassName),
          context: context)
      }
    }
    DetailRow("Termination Grace Period", value: PodDetailsContent.terminationGracePeriod(pod))
    DetailLabelsRow("Node Selector", labels: pod.nodeSelectors)
    if !pod.tolerations.isEmpty {
      PodTolerationsRow(tolerations: pod.tolerations)
    }
    if pod.affinityNumber > 0, let affinity = spec?.affinity {
      DetailRow("Affinities") {
        ResourceYAMLToggle(label: String(pod.affinityNumber), text: KubeYAML.dump(affinity))
      }
    }
    DetailLabelsRow("Requests", labels: requests)
    DetailLabelsRow("Limits", labels: limits)
    if !pod.secrets.isEmpty {
      DetailRow("Secrets") {
        PodSecretsList(pod: pod, context: context)
      }
    }
    if !pod.conditions.isEmpty {
      DetailRow("Conditions") {
        FlowLayout(spacing: 4) {
          ForEach(Array(PodDetailsContent.sorted(pod.conditions).enumerated()), id: \.offset) { _, condition in
            Badge(condition.type, tone: PodDetailsContent.tone(condition))
              .disabled(condition.status == "False")
              .help(PodDetailsContent.tooltip(condition))
          }
        }
      }
    }
    if !pod.initContainers.isEmpty {
      DetailSectionTitle("Init Containers")
      ForEach(pod.allContainersWithType.filter { $0.type == .initContainers }, id: \.name) { container in
        PodContainerDetails(pod: pod, container: container, context: context)
      }
    }
    DetailSectionTitle("Containers")
    ForEach(pod.allContainersWithType.filter { $0.type == .containers }, id: \.name) { container in
      PodContainerDetails(pod: pod, container: container, context: context)
    }
    if !pod.ephemeralContainers.isEmpty {
      DetailSectionTitle("Ephemeral Containers")
      Text("Stopped ephemeral containers remain listed until the pod is deleted.")
        .foregroundStyle(.secondary)
      ForEach(pod.allContainersWithType.filter { $0.type == .ephemeralContainers }, id: \.name) { container in
        PodContainerDetails(pod: pod, container: container, context: context)
      }
    }
    PodVolumesSection(pod: pod, context: context)
  }
}

/// The columns of the tolerations table and what each sorts by (`PodTolerations`). The Value column
/// has no sort in the Electron app.
enum PodTolerationsTable {
  enum Column: String, CaseIterable {
    case key, `operator`, value, effect, seconds

    var title: String { self == .seconds ? "Seconds" : rawValue.prefix(1).uppercased() + rawValue.dropFirst() }

    var isSortable: Bool { self != .value }

    func sortKey(_ toleration: Toleration) -> SortKey {
      switch self {
      case .key: .optional(toleration.key)
      case .operator: .optional(toleration.operator)
      case .effect: .optional(toleration.effect)
      case .seconds: toleration.tolerationSeconds.map { .number(Double($0)) } ?? SortKey.none
      case .value: SortKey.none
      }
    }
  }

  /// The tolerations in the order of the sort; as they came without one.
  static func sorted(_ tolerations: [Toleration], by sort: ListSortParams) -> [Toleration] {
    guard let id = sort.sortBy, let column = Column(rawValue: id), column.isSortable, let direction = sort.orderBy
    else { return tolerations }
    return ListSorting.sorted(tolerations, by: { column.sortKey($0) }, direction: direction)
  }

  /// The sort after a click on a header: nothing happens for a column that does not sort.
  static func toggled(_ sort: ListSortParams, column: Column) -> ListSortParams {
    column.isSortable ? sort.toggled(column: column.rawValue) : sort
  }
}

/// The tolerations of a pod, behind a Show / Hide toggle (`PodDetailsTolerations`). A click on a
/// header sorts the table.
struct PodTolerationsRow: View {
  let tolerations: [Toleration]
  @State private var sort = ListSortParams()

  var body: some View {
    DetailDisclosureRow("Tolerations (\(tolerations.count))") {
      Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 4) {
        GridRow {
          ForEach(PodTolerationsTable.Column.allCases, id: \.self) { column in
            header(column)
          }
        }
        .foregroundStyle(.secondary)
        Divider()
        ForEach(Array(PodTolerationsTable.sorted(tolerations, by: sort).enumerated()), id: \.offset) { _, toleration in
          GridRow {
            Text(toleration.key ?? "")
            Text(toleration.operator ?? "")
            Text(toleration.value ?? "")
            Text(toleration.effect ?? "")
            Text(toleration.tolerationSeconds.map(String.init) ?? "")
          }
          .textSelection(.enabled)
        }
      }
    }
  }

  @ViewBuilder private func header(_ column: PodTolerationsTable.Column) -> some View {
    if column.isSortable {
      Button {
        sort = PodTolerationsTable.toggled(sort, column: column)
      } label: {
        HStack(spacing: 2) {
          Text(column.title)
          if sort.sortBy == column.rawValue {
            Image(systemName: sort.orderBy == .desc ? "chevron.down" : "chevron.up").imageScale(.small)
          }
        }
      }
      .buttonStyle(.plain)
      .accessibilityLabel("Sort by \(column.title)")
    } else {
      Text(column.title)
    }
  }
}

/// The secrets the volumes of a pod name: a link for each that exists, else its name
/// (`PodDetailsSecrets`).
struct PodSecretsList: View {
  let pod: Pod
  let context: ResourceContext
  @State private var existing: Set<String> = []

  var body: some View {
    VStack(alignment: .leading, spacing: 2) {
      ForEach(Array(pod.secrets.enumerated()), id: \.offset) { _, name in
        if existing.contains(name) {
          ResourceCells.link(
            name, to: context.link(kind: "Secret", apiVersion: "v1", name: name, namespace: pod.namespace),
            context: context)
        } else {
          Text(name)
        }
      }
    }
    .task(id: pod.secrets) {
      var found: Set<String> = []
      for name in pod.secrets {
        if (try? await context.session.client.get(
          Secret.self, resource: Secret.resource, name: name, namespace: pod.namespace)) != nil
        {
          found.insert(name)
        }
      }
      existing = found
    }
  }
}

/// One container of a pod (`PodDetailsContainer`).
struct PodContainerDetails: View {
  let pod: Pod
  let container: ContainerWithType
  let context: ResourceContext

  var body: some View {
    let spec = container.container
    let status = pod.containerStatuses().first { $0.name == container.name }
    let isDefault = PodDisplay.defaultContainerName(of: pod) == container.name
    let state = PodDisplay.stateName(status)
    let lastState = PodDisplay.stateName(status?.lastState)

    VStack(alignment: .leading, spacing: 0) {
      HStack(spacing: 6) {
        StatusBrick(PodDisplay.brick(container, status), label: container.name)
        Text(container.name).fontWeight(.semibold)
        if isDefault { Text("(default)").foregroundStyle(.secondary) }
      }
      .padding(.vertical, 6)
      if container.type == .ephemeralContainers {
        PodDebugContainerActions(pod: pod, container: container.name, context: context)
      }
      if let status {
        DetailRow("Status") {
          Text(PodDisplay.stateSummary(container, status, state: state.isEmpty ? "unknown" : state))
        }
        if !lastState.isEmpty {
          DetailRow("Last Status") { PodLastState(lastState: lastState, status: status) }
        }
      }
      if let image = spec.image, !image.isEmpty {
        DetailRow("Image") {
          Badge(image, wraps: true)
            .help(status?.imageID ?? "")
        }
      } else {
        DetailRow("Image", value: nil)
      }
      if let policy = spec.imagePullPolicy, !policy.isEmpty, policy != "IfNotPresent" {
        DetailRow("ImagePullPolicy", value: policy)
      }
      if let ports = spec.ports, !ports.isEmpty {
        DetailRow("Ports") {
          VStack(alignment: .leading, spacing: 4) {
            ForEach(Array(ports.enumerated()), id: \.offset) { _, port in
              PodContainerPortRow(pod: pod, port: port, context: context)
            }
          }
        }
      }
      PodContainerEnvironment(pod: pod, container: spec, context: context)
      if let mounts = spec.volumeMounts, !mounts.isEmpty {
        DetailRow("Mounts") {
          VStack(alignment: .leading, spacing: 2) {
            ForEach(Array(mounts.enumerated()), id: \.offset) { _, mount in
              Text(mount.mountPath)
              Text("from \(mount.name) (\(mount.readOnly == true ? "ro" : "rw"))")
                .foregroundStyle(.secondary)
            }
          }
        }
      }
      DetailLabelsRow("Liveness", labels: pod.livenessProbe(spec))
      DetailLabelsRow("Readiness", labels: pod.readinessProbe(spec))
      DetailLabelsRow("Startup", labels: pod.startupProbe(spec))
      if let command = spec.command { DetailRow("Command", value: command.joined(separator: " ")) }
      if let args = spec.args { DetailRow("Arguments", value: args.joined(separator: " ")) }
      DetailLabelsRow("Requests", labels: PodDetailsContent.resourceStrings(spec.resources?.requests))
      DetailLabelsRow("Limits", labels: PodDetailsContent.resourceStrings(spec.resources?.limits))
      DetailLabelsRow("Resize Policy", labels: PodContainerDetails.resizePolicies(spec))
    }
    .padding(.bottom, 8)
  }

  /// `resourceName=restartPolicy` of each entry.
  static func resizePolicies(_ container: Container) -> [String] {
    (container.resizePolicy?.arrayItems ?? []).map {
      "\($0["resourceName"]?.stringValue ?? "")=\($0["restartPolicy"]?.stringValue ?? "")"
    }
  }
}

/// The last state of a container: why it ended and when (`renderLastState`).
struct PodLastState: View {
  let lastState: String
  let status: PodContainerStatus

  var body: some View {
    if let terminated = status.lastState?.terminated {
      VStack(alignment: .leading, spacing: 2) {
        Text(lastState)
        Text("Reason: \(terminated.reason ?? "undefined") - exit code: \(terminated.exitCode.map(String.init) ?? "undefined")")
        HStack(spacing: 0) {
          Text("Started: ")
          ResourceTimestampText(timestamp: terminated.startedAt)
        }
        HStack(spacing: 0) {
          Text("Finished: ")
          ResourceTimestampText(timestamp: terminated.finishedAt)
        }
      }
    }
  }
}

/// A port of a container and the button that forwards it (`PodContainerPort`). A click on the port
/// forwards it and opens it in the browser; the button shows the state of the forward.
struct PodContainerPortRow: View {
  let pod: Pod
  let port: ContainerPort
  let context: ResourceContext

  /// "http: 0.0.0.0:8080 → 80/TCP".
  static func text(_ port: ContainerPort) -> String {
    let name = port.name.flatMap { $0.isEmpty ? nil : "\($0): " } ?? ""
    let host = port.hostPort.flatMap { $0 == 0 ? nil : "\(port.hostIP ?? "0.0.0.0"):\($0) → " } ?? ""
    return "\(name)\(host)\(port.containerPort)/\(port.protocolName ?? "TCP")"
  }

  var body: some View {
    PortForwardPortRow(
      text: Self.text(port),
      target: PortForwardTarget(
        kind: "pod", namespace: pod.namespace ?? "", name: pod.name, port: port.containerPort, portName: port.name),
      context: context, refresh: pod.metadata.resourceVersion)
  }
}
