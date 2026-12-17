/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import DesignSystem
import Foundation
import KubeKit
import SwiftUI

/// The stateful sets list at `/statefulsets`, their details and their menu (`StatefulSets`,
/// `StatefulSetDetails` and `StatefulSetMenu` of the Electron app).
@MainActor
enum StatefulSetsResources {
  static let path = "/statefulsets"

  static var registrations: [ClusterResourceRegistration] { [.list(path, list)] }

  enum Column {
    static let name = "name"
    static let namespace = "namespace"
    static let ready = "ready"
    static let desired = "desired"
    static let age = "age"
  }

  static var kind: ResourceKind<StatefulSet> {
    ResourceKind(
      StatefulSet.self,
      details: { set, context in AnyView(StatefulSetDetailsSection(statefulSet: set, context: context)) },
      menuItems: { set, context in
        [
          WorkloadMenus.logs(set, context: context),
          WorkloadMenus.scale(set, kindName: "StatefulSet", context: context),
          WorkloadMenus.restart(set, kindName: "StatefulSet", context: context),
        ].compactMap { $0 }
      })
  }

  static var list: ResourceList<StatefulSet> {
    ResourceList(
      kind: kind, title: "Stateful Sets", tableId: "workload_statefulsets", isConfigurable: true, columns: columns)
  }

  static func columns(_ context: ResourceContext) -> [ResourceColumn<StatefulSet>] {
    [
      .text(id: Column.name, title: "Name", minWidth: 120, idealWidth: 240) { $0.name },
      .namespace(context: context),
      ResourceColumn(
        id: Column.ready, title: "Ready", minWidth: 50, idealWidth: 70,
        sortKey: { $0.status?.readyReplicas.map { .number(Double($0)) } ?? .none }
      ) { Text(String($0.status?.readyReplicas ?? 0)) },
      ResourceColumn(
        id: Column.desired, title: "Desired", minWidth: 50, idealWidth: 70, sortKey: { .number(Double($0.replicas)) }
      ) { Text(String($0.replicas)) },
      .age(id: Column.age),
    ]
  }
}

/// The details of a stateful set, after its metadata (`StatefulSetDetails`).
struct StatefulSetDetailsSection: View {
  let statefulSet: StatefulSet
  let context: ResourceContext

  var body: some View {
    DetailLabelsRow("Selector", labels: statefulSet.selectors)
    DetailLabelsRow("Node Selector", labels: statefulSet.nodeSelectors)
    WorkloadLinesRow(name: "Images", lines: statefulSet.images)
    WorkloadTolerationsRow(tolerations: statefulSet.tolerations)
    WorkloadAffinitiesRow(template: statefulSet.spec?.template)
    WorkloadChildPods(
      context: context, id: statefulSet.id, select: { WorkloadLogic.pods(ownedBy: statefulSet.id, in: $0) }
    ) {
      pods, isLoaded in
      WorkloadPodStatusRow(pods: pods)
      WorkloadPodsSection(pods: pods, isLoaded: isLoaded, context: context, ownerKind: "StatefulSet")
    }
  }
}
