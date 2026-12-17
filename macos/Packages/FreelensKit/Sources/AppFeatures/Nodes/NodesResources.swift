/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import DesignSystem
import Foundation
import KubeKit
import SwiftUI

/// The nodes of a cluster: the list at `/nodes` (`NodesRoute` of the Electron app), the details of a node
/// (`NodeDetails`) and its menu (`NodeMenu`).
@MainActor
enum NodesResources {
  static let path = "/nodes"
  static let tableId = "nodes"

  static var registrations: [ClusterResourceRegistration] {
    [.page(path) { NodesPage(context: $0) }, .kind(kind)]
  }

  /// The ids of the columns, as `columnId` of the Electron list.
  enum Column {
    static let name = "name"
    static let cpu = "cpu"
    static let memory = "memory"
    static let disk = "disk"
    static let pods = "pods"
    static let instanceType = "instanceType"
    static let nodeGroup = "nodeGroup"
    static let capacityType = "capacityType"
    static let taints = "taints"
    static let roles = "roles"
    static let version = "version"
    static let kernelVersion = "kernelVersion"
    static let internalIp = "internalIp"
    static let age = "age"
    static let schedulable = "schedulable"
    static let conditions = "condition"
  }

  static var kind: ResourceKind<Node> {
    ResourceKind(
      Node.self, details: { node, context in AnyView(NodeDetailsSection(node: node, context: context)) },
      menuItems: { node, context in NodeMenus.items(node, context: context) })
  }

  static func list(model: NodesPageModel) -> ResourceList<Node> {
    ResourceList(
      kind: kind, title: "Nodes", tableId: tableId,
      searchFilters: [
        { $0.searchFields },
        { [$0.roleLabels] },
        { [$0.kubeletVersion] },
        { [$0.kernelVersion] },
        { [$0.conditionText] },
        { [$0.internalIP ?? ""] },
        { [$0.externalIP ?? ""] },
        { [NodeLogic.instanceType($0)] },
        { [NodeLogic.nodeGroup($0)] },
        { [NodeLogic.capacityType($0)] },
      ],
      isConfigurable: true,
      defaultHiddenColumns: [Column.pods, Column.instanceType, Column.nodeGroup, Column.capacityType, Column.kernelVersion],
      isSelectable: false, columns: { context in columns(context, model: model) })
  }

  static func columns(_ context: ResourceContext, model: NodesPageModel) -> [ResourceColumn<Node>] {
    [
      .text(id: Column.name, title: "Name", minWidth: 120, idealWidth: 240) { $0.name },
      ResourceColumn(
        id: Column.cpu, title: "CPU", minWidth: 80, idealWidth: 130,
        sortKey: { [index = model.index] node in .list(index.lastValues(of: node, ["cpuUsage"]).map { .number($0) }) }
      ) { node in
        NodeUsageCell(
          usage: cpuUsage(node, model: model), tint: .blue, label: "CPU", node: node)
      },
      ResourceColumn(
        id: Column.memory, title: "Memory", minWidth: 80, idealWidth: 130,
        sortKey: { [index = model.index] node in
          .list(index.lastValues(of: node, ["memoryUsage"]).map { .number($0) })
        }
      ) { node in
        NodeUsageCell(usage: memoryUsage(node, model: model), tint: .purple, label: "Memory", node: node)
      },
      ResourceColumn(
        id: Column.disk, title: "Disk", minWidth: 80, idealWidth: 130,
        sortKey: { [index = model.index] node in .list(index.lastValues(of: node, ["fsUsage"]).map { .number($0) }) }
      ) { node in
        NodeUsageCell(
          usage: NodeLogic.diskUsage(prometheus: model.prometheusValues(of: node, usage: "fsUsage", capacity: "fsSize")),
          tint: .yellow, label: "Disk", node: node)
      },
      ResourceColumn(
        id: Column.pods, title: "Pods", minWidth: 80, idealWidth: 130,
        sortKey: { [pods = model.pods] node in .number(Double(NodeLogic.nonTerminated(pods, on: node).count)) }
      ) { node in
        NodePodsCell(usage: NodeLogic.podsUsage(node: node, pods: model.pods, podsLoaded: model.podsLoaded))
      },
      .text(id: Column.instanceType, title: "Instance Type", minWidth: 80, idealWidth: 120) {
        NodeLogic.instanceType($0)
      },
      .text(id: Column.nodeGroup, title: "Node Group", minWidth: 80, idealWidth: 160) { NodeLogic.nodeGroup($0) },
      .text(id: Column.capacityType, title: "Capacity", minWidth: 60, idealWidth: 100) { NodeLogic.capacityType($0) },
      .text(id: Column.roles, title: "Roles", minWidth: 80, idealWidth: 140) { $0.roleLabels },
      ResourceColumn(
        id: Column.taints, title: "Taints", minWidth: 50, idealWidth: 70, sortKey: { .number(Double($0.taints.count)) }
      ) { node in
        Text(String(node.taints.count))
          .help(node.taints.map(\.formatted).joined(separator: "\n"))
      },
      .text(id: Column.version, title: "Version", minWidth: 70, idealWidth: 110) { $0.kubeletVersion },
      .text(id: Column.kernelVersion, title: "Kernel Version", minWidth: 80, idealWidth: 160) { $0.kernelVersion },
      .text(id: Column.internalIp, title: "Internal IP", minWidth: 80, idealWidth: 130) { $0.internalIP ?? "" },
      .age(id: Column.age),
      ResourceColumn(
        id: Column.schedulable, title: "Schedulable", minWidth: 70, idealWidth: 90,
        sortKey: { .text($0.isUnschedulable ? "False" : "True") }
      ) { node in
        Badge(node.isUnschedulable ? "False" : "True", tone: node.isUnschedulable ? .error : .success)
      },
      ResourceColumn(
        id: Column.conditions, title: "Conditions", minWidth: 120, idealWidth: 220,
        sortKey: { .text($0.conditionText) }
      ) { node in
        ConfigConditionsList(conditions: node.conditions)
      },
    ]
  }

  // MARK: Usage

  static func cpuUsage(_ node: Node, model: NodesPageModel) -> NodeLogic.Usage {
    let pods = NodeLogic.nonTerminated(model.pods, on: node)
    return NodeLogic.cpuUsage(
      node: node, kubeUsage: model.kubeUsage(of: node).cpu, requests: NodeLogic.requests(of: pods).cpu,
      prometheus: model.prometheusValues(of: node, usage: "cpuUsage", capacity: "cpuCapacity"),
      podsLoaded: model.podsLoaded)
  }

  static func memoryUsage(_ node: Node, model: NodesPageModel) -> NodeLogic.Usage {
    let pods = NodeLogic.nonTerminated(model.pods, on: node)
    return NodeLogic.memoryUsage(
      node: node, kubeUsage: model.kubeUsage(of: node).memory, requests: NodeLogic.requests(of: pods).memory,
      prometheus: model.prometheusValues(
        of: node, usage: "workloadMemoryUsage", capacity: "memoryAllocatableCapacity"),
      podsLoaded: model.podsLoaded)
  }
}

/// The Nodes page: the list, with the usage, the pods and the Prometheus numbers it shows loaded while
/// it is open.
struct NodesPage: View {
  let context: ResourceContext
  @State private var model = NodesPageModel()
  var drains: NodeDrains = .shared

  var body: some View {
    // Reading these makes the page, and with it the sort, follow new metrics and pods.
    let _ = (model.version, model.pods, model.podsLoaded)
    ResourceListPage(list: NodesResources.list(model: model), context: context)
      .task(id: context.clusterId) {
        await drains.loadInstallationId(context.resources.messaging)
        await model.run(session: context.session, notifications: context.resources.notifications)
      }
      .task(id: context.clusterId) {
        // The marks a killed app left, once the nodes and the installation are known.
        await drains.loadInstallationId(context.resources.messaging)
        for await snapshot in await context.session.nodes.updates() where snapshot.isLoaded {
          await drains.unmarkStale(nodes: snapshot.items, context: context)
          break
        }
      }
      .nodeDrainSheet(drains)
  }
}

/// A usage cell: a bar over a line of text, and the tooltip (`renderUsage`).
struct NodeUsageCell: View {
  let usage: NodeLogic.Usage
  let tint: Color
  let label: String
  let node: Node

  var body: some View {
    if usage.bar == nil && usage.text == nil {
      Text("N/A")
        .font(.caption)
        .frame(maxWidth: .infinity, alignment: .trailing)
    } else {
      VStack(alignment: .trailing, spacing: 4) {
        if let bar = usage.bar {
          NodeLineProgress(bar: bar, tint: tint)
            .frame(height: 5)
        }
        if let text = usage.text {
          Text(text)
            .font(.caption)
            .monospacedDigit()
        }
      }
      .frame(maxWidth: .infinity, alignment: .trailing)
      .help(usage.tooltip.joined(separator: "\n"))
      .accessibilityElement(children: .ignore)
      .accessibilityLabel("\(label) of \(node.name)")
      .accessibilityValue(([usage.text].compactMap { $0 } + usage.tooltip).joined(separator: ". "))
    }
  }
}

/// The pods cell: the number of pods against what the node runs.
struct NodePodsCell: View {
  let usage: NodeLogic.PodsUsage?

  var body: some View {
    if let usage {
      VStack(alignment: .trailing, spacing: 4) {
        if usage.capacity != 0 {
          NodeLineProgress(
            bar: NodeLogic.Usage.Bar(max: Double(usage.capacity), value: Double(usage.count), secondary: nil),
            tint: .accentColor
          )
          .frame(height: 5)
        }
        Text(usage.text)
          .font(.caption)
          .monospacedDigit()
      }
      .frame(maxWidth: .infinity, alignment: .trailing)
      .help(usage.tooltip ?? "")
      .accessibilityElement(children: .ignore)
      .accessibilityLabel("Pods")
      .accessibilityValue(usage.tooltip ?? usage.text)
    } else {
      Text("N/A")
        .font(.caption)
        .frame(maxWidth: .infinity, alignment: .trailing)
    }
  }
}

/// `LineProgress`: a rounded bar, with a lighter bar behind it for a second value such as the requests.
struct NodeLineProgress: View {
  let bar: NodeLogic.Usage.Bar
  let tint: Color

  var body: some View {
    GeometryReader { proxy in
      ZStack(alignment: .leading) {
        Capsule().fill(.quaternary)
        if let secondary = bar.secondary {
          Capsule()
            .fill(tint.opacity(0.5))
            .frame(width: proxy.size.width * NodeLogic.Usage.Bar.fraction(secondary, max: bar.max))
        }
        Capsule()
          .fill(tint)
          .frame(width: proxy.size.width * NodeLogic.Usage.Bar.fraction(bar.value, max: bar.max))
      }
    }
    .accessibilityHidden(true)
  }
}
