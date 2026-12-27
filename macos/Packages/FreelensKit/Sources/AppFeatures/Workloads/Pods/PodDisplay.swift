/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import DesignSystem
import Foundation
import KubeKit

/// What the pod views show about a pod, as text and as states. Pure functions of the model, so that
/// the list, the details and the menus agree and tests need no view.
enum PodDisplay {
  static let defaultContainerAnnotation = "kubectl.kubernetes.io/default-container"

  // MARK: Containers

  /// `findOptimalDefaultContainer`: the container the annotation names when it is in the list, else
  /// the first one.
  static func defaultContainer<C: Sendable>(
    in containers: [C], name: (C) -> String, annotations: [String: String]?
  ) -> C? {
    if let wanted = annotations?[defaultContainerAnnotation], !wanted.isEmpty,
      let found = containers.first(where: { name($0) == wanted })
    {
      return found
    }
    return containers.first
  }

  /// `findOptimalDefaultContainerOfPod`.
  static func defaultContainerName(of pod: Pod) -> String? {
    defaultContainer(in: pod.allContainers, name: \.name, annotations: pod.metadata.annotations)?.name
  }

  /// The key of the state of a container status: `running`, `waiting`, `terminated`, or empty.
  static func stateName(_ status: PodContainerStatus?) -> String {
    stateName(status?.state)
  }

  static func stateName(_ state: ContainerState?) -> String {
    if state?.running != nil { return "running" }
    if state?.waiting != nil { return "waiting" }
    if state?.terminated != nil { return "terminated" }
    return ""
  }

  /// `containerStatusClassName`.
  static func containerClass(_ container: ContainerWithType, _ status: PodContainerStatus?) -> String {
    let state = stateName(status)
    let lastState = stateName(status?.lastState)
    if state == "terminated" { return "terminated" }
    if container.type == .ephemeralContainers, lastState == "terminated" { return "terminated" }
    if container.type == .ephemeralContainers { return "container-ephemeral" }
    if status?.ready == true, (status?.restartCount ?? 0) > 0 { return "restarted" }
    if status?.ready == true { return "running" }
    if state == "running" { return "waiting" }
    return state
  }

  static func brick(_ container: ContainerWithType, _ status: PodContainerStatus?) -> BrickState {
    BrickState(statusName: containerClass(container, status))
  }

  /// The title line of the tooltip of a container brick and of the status in the details:
  /// "running, restarted, ready - reason (exit code: 1)".
  static func stateSummary(
    _ container: ContainerWithType, _ status: PodContainerStatus?, state: String, isDefault: Bool = false
  ) -> String {
    var text = state
    if container.type == .initContainers { text += ", init" }
    if container.type == .ephemeralContainers { text += ", ephemeral" }
    if (status?.restartCount ?? 0) > 0 { text += ", restarted" }
    if status?.ready == true { text += ", ready" }
    if isDefault { text += ", default" }
    if let terminated = status?.state?.terminated {
      text += " - \(terminated.reason ?? "undefined") (exit code: \(terminated.exitCode.map(String.init) ?? "undefined"))"
    }
    return text
  }

  /// The tooltip of the brick of a container (`renderState`): the name with its summary, then the
  /// fields of the state.
  static func brickTooltip(
    _ container: ContainerWithType, _ status: PodContainerStatus?, isDefault: Bool
  ) -> String {
    let state = stateName(status)
    guard !state.isEmpty else { return container.name }
    var lines = ["\(container.name) \(stateSummary(container, status, state: state, isDefault: isDefault))"]
    for (name, value) in stateFields(status?.state) {
      lines.append("\(name): \(value)")
    }
    return lines.joined(separator: "\n")
  }

  /// The fields of a state as `startCase(name)` and the value, in the order the API names them.
  static func stateFields(_ state: ContainerState?) -> [(String, String)] {
    if let running = state?.running {
      return [("Started At", running.startedAt ?? "")]
    }
    if let waiting = state?.waiting {
      return [("Reason", waiting.reason), ("Message", waiting.message)].compactMap { name, value in
        value.map { (name, $0) }
      }
    }
    if let terminated = state?.terminated {
      var fields: [(String, String)] = []
      if let value = terminated.startedAt { fields.append(("Started At", value)) }
      if let value = terminated.finishedAt { fields.append(("Finished At", value)) }
      if let value = terminated.exitCode { fields.append(("Exit Code", String(value))) }
      if let value = terminated.reason { fields.append(("Reason", value)) }
      if let value = terminated.containerID { fields.append(("Container ID", value)) }
      if let value = terminated.message { fields.append(("Message", value)) }
      if let value = terminated.signal { fields.append(("Signal", String(value))) }
      return fields
    }
    return []
  }

  // MARK: Status

  /// The status color of the text of a status, as `pod-status-colors`. Statuses the stylesheet does not
  /// name keep the text color.
  static func tone(forStatus status: String) -> StatusTone? {
    switch BrickState(statusName: status) {
    case .running, .restarted: .ok
    case .pending, .waiting: .warning
    case .evicted, .failed, .crashLoopBackOff, .error: .error
    case .succeeded, .completed: .success
    case .terminating, .finalizing, .terminated: .terminated
    case .containerCreating, .containerEphemeral: .info
    case .unknown: nil
    }
  }

  // MARK: Ports

  /// `getPodContainerPorts`: the ports of the containers, not of the init or ephemeral ones.
  static func ports(of pod: Pod) -> [ContainerPort] {
    pod.containers.flatMap { $0.ports ?? [] }
  }

  /// `formatPort`: "80/TCP", "http:8080/TCP".
  static func formatPort(_ port: ContainerPort) -> String {
    let name = port.name.flatMap { $0.isEmpty ? nil : "\($0):" } ?? ""
    return "\(name)\(port.containerPort)/\(port.protocolName ?? "TCP")"
  }

  /// The ports column: the numbers, or a dash.
  static func portsLabel(_ pod: Pod) -> String {
    let ports = ports(of: pod)
    return ports.isEmpty ? "-" : ports.map { String($0.containerPort) }.joined(separator: ", ")
  }

  static func portsTooltip(_ pod: Pod) -> String {
    ports(of: pod).map(formatPort).joined(separator: ", ")
  }

  /// The texts of the ports the search looks at: name, number and protocol of each.
  static func portSearchTexts(_ pod: Pod) -> [String] {
    ports(of: pod).flatMap { [$0.name ?? "", String($0.containerPort), $0.protocolName ?? ""] }
  }

  // MARK: Metrics

  /// `bytesToUnitsAligned`: the memory with one decimal, in `Ki` below 1 KiB; `N/A` without a value.
  static func memoryText(_ bytes: Double) -> String {
    if bytes.isNaN || !bytes.isFinite { return "N/A" }
    if bytes < 1024 { return String(format: "%.1fKi", bytes / 1024) }
    let units = ["B", "Ki", "Mi", "Gi", "Ti", "Pi", "Ei"]
    let index = min(Int((log(bytes) / log(1024)).rounded(.down)), units.count - 1)
    return String(format: "%.1f%@", bytes / pow(1024, Double(index)), units[index])
  }

  /// The CPU column: cores with three decimals, or `N/A`.
  static func cpuText(_ cores: Double) -> String {
    cores.isNaN ? "N/A" : String(format: "%.3f", cores)
  }

  // MARK: Delete

  /// The facts the menu needs to offer the delete modes of a pod.
  static func deletable(_ pod: Pod) -> DeletableObject {
    DeletableObject(
      kind: "Pod", namespace: pod.namespace, name: pod.name, isTerminating: pod.metadata.deletionTimestamp != nil,
      hasFinalizers: !pod.finalizers.isEmpty, podPhase: pod.statusPhase,
      terminationGracePeriodSeconds: pod.spec?.terminationGracePeriodSeconds,
      hasActiveContainers: pod.containerStatuses().contains { $0.state?.running != nil || $0.state?.waiting != nil })
  }
}
