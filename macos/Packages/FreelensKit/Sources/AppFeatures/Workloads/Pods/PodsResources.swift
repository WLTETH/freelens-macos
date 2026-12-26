/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import DesignSystem
import Foundation
import KubeKit
import SwiftUI

/// The pods of a cluster: the list at `/pods` (`Pods` of the Electron app), the details of a pod
/// (`PodDetails`) and its menu.
@MainActor
enum PodsResources {
  static let path = "/pods"

  static var registrations: [ClusterResourceRegistration] {
    [
      .page(path) { PodsPage(context: $0) },
      .kind(kind),
    ]
  }

  /// The ids of the columns, as `columnId` of the column injectables.
  enum Column {
    static let name = "name"
    static let warning = "warning"
    static let namespace = "namespace"
    static let containers = "containers"
    static let ports = "ports"
    static let cpuUsage = "cpuUsage"
    static let memoryUsage = "memoryUsage"
    static let restarts = "restarts"
    static let owners = "owners"
    static let ip = "ip"
    static let node = "node"
    static let qos = "qos"
    static let age = "age"
    static let status = "status"
    static let logs = "logs"
  }

  static let tableId = "workloads_pods"

  static var kind: ResourceKind<Pod> {
    ResourceKind(
      Pod.self, details: { pod, context in AnyView(PodDetailsSection(pod: pod, context: context)) },
      menuItems: { pod, context in menuItems(pod, context: context) }, deletable: PodDisplay.deletable)
  }

  static func list(model: PodsPageModel) -> ResourceList<Pod> {
    ResourceList(
      kind: kind, title: "Pods", tableId: tableId,
      searchFilters: [
        { $0.searchFields },
        { [$0.statusMessage] },
        { [$0.status?.podIP ?? ""] },
        { [$0.nodeName ?? ""] },
        { PodDisplay.portSearchTexts($0) },
      ],
      isConfigurable: true, defaultHiddenColumns: [Column.ip, Column.node, Column.qos],
      columns: { context in columns(context, model: model) })
  }

  /// The columns in the order of their priority in the Electron app, the highest first.
  static func columns(_ context: ResourceContext, model: PodsPageModel) -> [ResourceColumn<Pod>] {
    [
      .text(id: Column.name, title: "Name", minWidth: 120, idealWidth: 240) { $0.name },
      ResourceColumn(id: Column.warning, title: "Warning", minWidth: 28, idealWidth: 60) { pod in
        PodWarningCell(message: model.warning(of: pod))
      },
      .namespace(context: context),
      ResourceColumn(
        id: Column.containers, title: "Containers", minWidth: 60, idealWidth: 90,
        sortKey: { .number(Double($0.containerStatuses().count)) }
      ) { pod in
        PodContainersCell(pod: pod)
      },
      ResourceColumn(
        id: Column.ports, title: "Ports", minWidth: 50, idealWidth: 110,
        sortKey: { .number(Double(PodDisplay.ports(of: $0).first?.containerPort ?? 0)) }
      ) { pod in
        ResourceCells.text(PodDisplay.portsLabel(pod))
          .help(PodDisplay.portsTooltip(pod))
      },
      ResourceColumn(
        id: Column.cpuUsage, title: "CPU", minWidth: 50, idealWidth: 70,
        sortKey: { [index = model.metricsIndex] pod in .number(PodsPageModel.sortValue(index.usage(of: pod).cpu)) }
      ) { pod in
        Text(PodDisplay.cpuText(model.usage(of: pod).cpu))
          .monospacedDigit()
          .frame(maxWidth: .infinity, alignment: .trailing)
      },
      ResourceColumn(
        id: Column.memoryUsage, title: "Memory", minWidth: 60, idealWidth: 80,
        sortKey: { [index = model.metricsIndex] pod in .number(PodsPageModel.sortValue(index.usage(of: pod).memory)) }
      ) { pod in
        Text(PodDisplay.memoryText(model.usage(of: pod).memory))
          .monospacedDigit()
          .frame(maxWidth: .infinity, alignment: .trailing)
      },
      ResourceColumn(
        id: Column.restarts, title: "Restarts", minWidth: 50, idealWidth: 60, sortKey: { .number(Double($0.restartsCount)) }
      ) {
        Text(String($0.restartsCount))
      },
      .owners(context: context),
      ResourceColumn(
        id: Column.ip, title: "IP", minWidth: 80, idealWidth: 120, sortKey: { .optional($0.status?.podIP) }
      ) {
        ResourceCells.text($0.status?.podIP ?? "")
      },
      ResourceColumn(
        id: Column.node, title: "Node", minWidth: 80, idealWidth: 140, sortKey: { .optional($0.nodeName) }
      ) { pod in
        ResourceCells.link(
          pod.nodeName ?? "", to: nodeLink(pod, context: context), context: context)
      },
      ResourceColumn(id: Column.qos, title: "QoS", minWidth: 60, idealWidth: 90, sortKey: { .text($0.qosClass) }) {
        ResourceCells.text($0.qosClass)
      },
      .age(id: Column.age),
      ResourceColumn(
        id: Column.status, title: "Status", minWidth: 70, idealWidth: 110, sortKey: { .text($0.statusMessage) }
      ) { pod in
        ResourceCells.status(pod.statusMessage, tone: PodDisplay.tone(forStatus: pod.statusMessage))
      },
      ResourceColumn(id: Column.logs, title: "Logs", minWidth: 28, idealWidth: 28, maxWidth: 28) { pod in
        PodLogsButton(pod: pod, context: context)
      },
    ]
  }

  static func nodeLink(_ pod: Pod, context: ResourceContext) -> ResourceLink? {
    guard let node = pod.nodeName, !node.isEmpty else { return nil }
    return context.link(kind: "Node", apiVersion: "v1", name: node)
  }

  // MARK: Menu

  /// The items of the menu of a pod: Attach to Pod, Shell, Debug and Logs, which open in the dock. An item
  /// shows once the dock sets its action. A pod with one container has a plain item for each action,
  /// a pod with more has a submenu of its containers, the default one marked (`PodMenuItem`).
  static func menuItems(_ pod: Pod, context: ResourceContext) -> [ObjectMenuItem] {
    let actions = context.actions
    let reference = ResourceObjectRef(pod, clusterId: context.clusterId)
    let running = Set(pod.runningContainers.map(\.name))
    let all = pod.allContainersWithType
    let runningContainers = all.filter { running.contains($0.name) }
    let annotations = pod.metadata.annotations
    var items: [ObjectMenuItem] = []

    func add(
      _ id: String, _ title: String, image: String, containers: [ContainerWithType],
      action: (@MainActor (ResourceObjectRef, String?) -> Void)?
    ) {
      guard let action, let first = containers.first else { return }
      let defaultName = PodDisplay.defaultContainer(in: containers, name: \.name, annotations: annotations)?.name
      func run(_ name: String) -> @MainActor () -> Void {
        {
          context.hideDetails()
          action(reference, name)
        }
      }
      if containers.count == 1 {
        items.append(ObjectMenuItem(id: "\(id):\(first.name)", title: title, systemImage: image, action: run(first.name)))
        return
      }
      let children = containers.map { container in
        ObjectMenuItem(
          id: "\(id):\(container.name)",
          title: container.name + (container.name == defaultName ? " (default)" : ""), systemImage: image,
          action: run(container.name))
      }
      items.append(ObjectMenuItem(id: id, title: title, systemImage: image, children: children))
    }
    add("pod-attach-menu", "Attach to Pod", image: "link", containers: runningContainers, action: actions.attach)
    add("pod-shell-menu", "Shell", image: "terminal", containers: runningContainers, action: actions.shell)
    if actions.debug != nil {
      let reason = PodDebug.unavailableReason(pod)
      items.append(
        ObjectMenuItem(
          id: "debug-container-menu", title: "Debug...", systemImage: "ladybug", isDisabled: reason != nil,
          help: reason ?? "Debug pod"
        ) { PodDebugDialogs.shared.open(pod, context: context) })
    }
    add("pod-logs-menu", "Logs", image: "text.alignleft", containers: all, action: actions.logs)
    return items
  }
}

extension PodsPageModel {
  /// `isNaN(value) ? 0 : value`, the sort value of a usage column.
  nonisolated static func sortValue(_ value: Double) -> Double { value.isNaN ? 0 : value }
}

/// The Pods page: the list, with the metrics and the events it shows loaded while it is open.
struct PodsPage: View {
  let context: ResourceContext
  @State private var model = PodsPageModel()

  var body: some View {
    // Reading these makes the page, and with it the sort, follow new metrics and warnings.
    let _ = (model.metricsVersion, model.warnings)
    ResourceListPage(list: PodsResources.list(model: model), context: context)
      .podDebugSheet()
      .task(id: context.clusterId) { await model.runMetrics(session: context.session) }
      .task(id: context.clusterId) { await model.runEvents(session: context.session) }
  }
}

/// The icon of the Warning column, with the latest warning of the pod as its tooltip.
struct PodWarningCell: View {
  let message: String?

  var body: some View {
    if let message {
      Image(systemName: "exclamationmark.triangle")
        .foregroundStyle(StatusTone.warning.text)
        .help(message)
        .accessibilityLabel("Warning")
        .accessibilityValue(message)
    }
  }
}

/// A brick per container in the Containers column.
struct PodContainersCell: View {
  let pod: Pod

  var body: some View {
    let statuses = pod.containerStatuses()
    let defaultName = PodDisplay.defaultContainerName(of: pod)
    HStack(spacing: 3) {
      ForEach(Array(pod.allContainersWithType.enumerated()), id: \.offset) { _, container in
        let status = statuses.first { $0.name == container.name }
        StatusBrick(
          PodDisplay.brick(container, status),
          label: PodDisplay.brickTooltip(container, status, isDefault: container.name == defaultName))
      }
    }
  }
}

/// The Logs button of a row: the logs of the default container, once the dock offers them.
struct PodLogsButton: View {
  let pod: Pod
  let context: ResourceContext

  var body: some View {
    if let logs = context.actions.logs, let container = PodDisplay.defaultContainerName(of: pod) {
      Button {
        logs(ResourceObjectRef(pod, clusterId: context.clusterId), container)
      } label: {
        Label("View Logs", systemImage: "text.alignleft")
          .labelStyle(.iconOnly)
      }
      .buttonStyle(.borderless)
      .help("View Logs")
    }
  }
}
