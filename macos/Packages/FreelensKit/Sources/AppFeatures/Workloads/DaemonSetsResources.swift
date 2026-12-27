/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import DesignSystem
import Foundation
import KubeKit
import SwiftUI

/// The daemon sets list at `/daemonsets`, their details and their menu (`DaemonSets`,
/// `DaemonSetDetails` and `DaemonSetMenu` of the Electron app).
@MainActor
enum DaemonSetsResources {
  static let path = "/daemonsets"

  static var registrations: [ClusterResourceRegistration] { [.list(path, list)] }

  enum Column {
    static let name = "name"
    static let namespace = "namespace"
    static let desired = "desired"
    static let current = "current"
    static let ready = "ready"
    static let updated = "updated"
    static let available = "available"
    static let labels = "labels"
    static let age = "age"
  }

  static var kind: ResourceKind<DaemonSet> {
    ResourceKind(
      DaemonSet.self,
      details: { daemonSet, context in AnyView(DaemonSetDetailsSection(daemonSet: daemonSet, context: context)) },
      menuItems: { daemonSet, context in
        [
          WorkloadMenus.logs(daemonSet, context: context),
          WorkloadMenus.restart(daemonSet, kindName: "DaemonSet", context: context),
        ].compactMap { $0 }
      })
  }

  static var list: ResourceList<DaemonSet> {
    ResourceList(
      kind: kind, title: "Daemon Sets", tableId: "workload_daemonsets",
      searchFilters: [{ $0.searchFields }, { $0.labelStrings }], isConfigurable: true, columns: columns)
  }

  static func columns(_ context: ResourceContext) -> [ResourceColumn<DaemonSet>] {
    [
      .text(id: Column.name, title: "Name", minWidth: 120, idealWidth: 240) { $0.name },
      .namespace(context: context),
      number(Column.desired, "Desired", \.desiredNumberScheduled),
      number(Column.current, "Current", \.currentNumberScheduled),
      number(Column.ready, "Ready", \.numberReady),
      number(Column.updated, "Updated", \.updatedNumberScheduled),
      number(Column.available, "Available", \.numberAvailable),
      ResourceColumn(id: Column.labels, title: "Node Selector", minWidth: 120, idealWidth: 200) {
        WorkloadBadgesCell(labels: $0.nodeSelectors)
      },
      .age(id: Column.age),
    ]
  }

  /// A count of the status, which sorts as it is: a daemon set without one sorts first.
  static func number(_ id: String, _ title: String, _ field: KeyPath<DaemonSetStatus, Int?> & Sendable)
    -> ResourceColumn<DaemonSet>
  {
    ResourceColumn(
      id: id, title: title, minWidth: 50, idealWidth: 70,
      sortKey: { $0.status?[keyPath: field].map { .number(Double($0)) } ?? .none }
    ) { Text(String($0.status?[keyPath: field] ?? 0)) }
  }
}

/// The details of a daemon set, after its metadata (`DaemonSetDetails`).
struct DaemonSetDetailsSection: View {
  let daemonSet: DaemonSet
  let context: ResourceContext

  var body: some View {
    DetailLabelsRow("Selector", labels: daemonSet.selectors)
    DetailLabelsRow("Node Selector", labels: daemonSet.nodeSelectors)
    WorkloadLinesRow(name: "Images", lines: daemonSet.images)
    DetailRow("Strategy Type", value: daemonSet.spec?.updateStrategy?.type)
    WorkloadTolerationsRow(tolerations: daemonSet.tolerations)
    WorkloadAffinitiesRow(template: daemonSet.spec?.template)
    WorkloadChildPods(context: context, id: daemonSet.id, select: { WorkloadLogic.pods(ownedBy: daemonSet.id, in: $0) })
    {
      pods, isLoaded in
      WorkloadPodStatusRow(pods: pods)
      WorkloadPodsSection(pods: pods, isLoaded: isLoaded, context: context, ownerKind: "DaemonSet")
    }
  }
}
