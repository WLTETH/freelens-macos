/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import DesignSystem
import Foundation
import KubeKit
import SwiftUI

/// The replica sets list at `/replicasets`, their details and their menu (`ReplicaSets`,
/// `ReplicaSetDetails` and `ReplicaSetMenu` of the Electron app).
@MainActor
enum ReplicaSetsResources {
  static let path = "/replicasets"

  static var registrations: [ClusterResourceRegistration] { [.list(path, list)] }

  enum Column {
    static let name = "name"
    static let namespace = "namespace"
    static let desired = "desired"
    static let current = "current"
    static let ready = "ready"
    static let age = "age"
  }

  static var kind: ResourceKind<ReplicaSet> {
    ResourceKind(
      ReplicaSet.self,
      details: { set, context in AnyView(ReplicaSetDetailsSection(replicaSet: set, context: context)) },
      menuItems: { set, context in
        [
          WorkloadMenus.logs(set, context: context),
          WorkloadMenus.scale(set, kindName: "ReplicaSet", context: context),
        ].compactMap { $0 }
      })
  }

  static var list: ResourceList<ReplicaSet> {
    ResourceList(
      kind: kind, title: "Replica Sets", tableId: "workload_replicasets", isConfigurable: true, columns: columns)
  }

  static func columns(_ context: ResourceContext) -> [ResourceColumn<ReplicaSet>] {
    [
      .text(id: Column.name, title: "Name", minWidth: 120, idealWidth: 240) { $0.name },
      .namespace(context: context),
      number(Column.desired, "Desired") { $0.desired },
      number(Column.current, "Current") { $0.current },
      number(Column.ready, "Ready") { $0.ready },
      .age(id: Column.age),
    ]
  }

  static func number(_ id: String, _ title: String, value: @escaping @Sendable (ReplicaSet) -> Int)
    -> ResourceColumn<ReplicaSet>
  {
    ResourceColumn(id: id, title: title, minWidth: 50, idealWidth: 70, sortKey: { .number(Double(value($0))) }) {
      Text(String(value($0)))
    }
  }
}

/// The details of a replica set, after its metadata (`ReplicaSetDetails`).
struct ReplicaSetDetailsSection: View {
  let replicaSet: ReplicaSet
  let context: ResourceContext

  var body: some View {
    DetailLabelsRow("Selector", labels: replicaSet.selectors)
    DetailLabelsRow("Node Selector", labels: replicaSet.nodeSelectors)
    WorkloadLinesRow(name: "Images", lines: replicaSet.images)
    DetailRow("Replicas", value: Self.replicasText(replicaSet))
    WorkloadTolerationsRow(tolerations: replicaSet.tolerations)
    WorkloadAffinitiesRow(template: replicaSet.spec?.template)
    WorkloadChildPods(
      context: context, id: replicaSet.id, select: { WorkloadLogic.pods(ownedBy: replicaSet.id, in: $0) }
    ) {
      pods, isLoaded in
      WorkloadPodStatusRow(pods: pods)
      WorkloadPodsSection(pods: pods, isLoaded: isLoaded, context: context, ownerKind: "ReplicaSet")
    }
  }

  /// "2 current / 3 desired": the available and the total replicas of the status.
  static func replicasText(_ replicaSet: ReplicaSet) -> String {
    "\(replicaSet.status?.availableReplicas ?? 0) current / \(replicaSet.status?.replicas ?? 0) desired"
  }
}
