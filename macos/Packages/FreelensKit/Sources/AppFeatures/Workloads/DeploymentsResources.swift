/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import DesignSystem
import Foundation
import KubeKit
import SwiftUI

/// The deployments list at `/deployments`, their details and their menu (`Deployments`,
/// `DeploymentDetails` and `DeploymentMenu` of the Electron app).
@MainActor
enum DeploymentsResources {
  static let path = "/deployments"

  static var registrations: [ClusterResourceRegistration] { [.list(path, list)] }

  enum Column {
    static let name = "name"
    static let namespace = "namespace"
    static let replicas = "replicas"
    static let ready = "ready"
    static let desired = "desired"
    static let updated = "updated"
    static let available = "available"
    static let age = "age"
    static let condition = "condition"
  }

  static var kind: ResourceKind<Deployment> {
    ResourceKind(
      Deployment.self,
      details: { deployment, context in AnyView(DeploymentDetailsSection(deployment: deployment, context: context)) },
      menuItems: { deployment, context in
        [
          WorkloadMenus.logs(deployment, context: context),
          WorkloadMenus.scale(deployment, kindName: "Deployment", context: context),
          WorkloadMenus.restart(deployment, kindName: "deployment", context: context),
        ].compactMap { $0 }
      })
  }

  static var list: ResourceList<Deployment> {
    ResourceList(
      kind: kind, title: "Deployments", tableId: "workload_deployments",
      searchFilters: [{ $0.searchFields }, { [$0.conditionsText()] }], isConfigurable: true,
      defaultHiddenColumns: [Column.replicas], columns: columns)
  }

  static func columns(_ context: ResourceContext) -> [ResourceColumn<Deployment>] {
    [
      .text(id: Column.name, title: "Name", minWidth: 120, idealWidth: 240) { $0.name },
      .namespace(context: context),
      ResourceColumn(
        id: Column.replicas, title: "Replicas", minWidth: 60, idealWidth: 80,
        sortKey: { .number(WorkloadLogic.replicasSortKey(of: $0)) }
      ) { ResourceCells.text(WorkloadLogic.replicasText(of: $0)) },
      number(Column.ready, "Ready") { $0.status?.readyReplicas ?? 0 },
      number(Column.desired, "Desired") { $0.replicas },
      number(Column.updated, "Updated") { $0.status?.updatedReplicas ?? 0 },
      number(Column.available, "Available") { $0.status?.availableReplicas ?? 0 },
      .age(id: Column.age),
      ResourceColumn(
        id: Column.condition, title: "Conditions", minWidth: 120, idealWidth: 220,
        sortKey: { .text($0.conditionsText()) }
      ) { WorkloadConditionsCell(conditions: $0.status?.conditions ?? []) },
    ]
  }

  static func number(_ id: String, _ title: String, value: @escaping @Sendable (Deployment) -> Int)
    -> ResourceColumn<Deployment>
  {
    ResourceColumn(id: id, title: title, minWidth: 50, idealWidth: 70, sortKey: { .number(Double(value($0))) }) {
      Text(String(value($0)))
    }
  }
}

/// The details of a deployment, after its metadata (`DeploymentDetails`).
struct DeploymentDetailsSection: View {
  let deployment: Deployment
  let context: ResourceContext

  var body: some View {
    DetailRow("Replicas", value: WorkloadLogic.replicasSummary(of: deployment))
    DetailLabelsRow("Selector", labels: deployment.selectors)
    DetailLabelsRow("Node Selector", labels: deployment.nodeSelectors)
    DetailRow("Strategy Type", value: deployment.spec?.strategy?.type)
    WorkloadConditionsRow(conditions: deployment.status?.conditions ?? [])
    WorkloadTolerationsRow(tolerations: deployment.tolerations)
    WorkloadAffinitiesRow(template: deployment.spec?.template)
    DeploymentReplicaSets(deployment: deployment, context: context)
    WorkloadChildPods(context: context, id: deployment.id, select: { WorkloadLogic.pods(of: deployment, in: $0) }) {
      pods, isLoaded in
      WorkloadPodsSection(pods: pods, isLoaded: isLoaded, context: context, ownerKind: "Deployment")
    }
  }
}

/// The replica sets of a deployment, its revisions (`DeploymentReplicaSets`).
struct DeploymentReplicaSets: View {
  let deployment: Deployment
  let context: ResourceContext
  @State private var replicaSets = WorkloadWatchedObjects<ReplicaSet>()
  @State private var pods = WorkloadWatchedObjects<Pod>()
  @State private var sort: Column = .pods

  enum Column: CaseIterable {
    case name, namespace, pods, age

    var title: String {
      switch self {
      case .name: "Name"
      case .namespace: "Namespace"
      case .pods: "Pods"
      case .age: "Age"
      }
    }
  }

  var body: some View {
    let owned = Self.replicaSets(of: deployment, in: replicaSets.items)
    Group {
      if owned.isEmpty && !replicaSets.isLoaded {
        ProgressView().frame(maxWidth: .infinity).accessibilityLabel("Loading")
      } else if !owned.isEmpty {
        let rows = Self.sorted(owned, by: sort, podCount: { WorkloadLogic.pods(ownedBy: $0.id, in: pods.items).count })
        DetailSectionTitle("Deploy Revisions")
        Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 6) {
          GridRow {
            ForEach(Column.allCases, id: \.self) { column in
              Button(column.title) { sort = column }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .accessibilityAddTraits(sort == column ? .isSelected : [])
            }
            Text("")
          }
          Divider()
          ForEach(rows, id: \.id) { replicaSet in
            GridRow {
              ResourceCells.link(
                replicaSet.name,
                to: context.link(
                  kind: "ReplicaSet", apiVersion: "apps/v1", name: replicaSet.name, namespace: replicaSet.namespace),
                context: context)
              ResourceCells.namespaceBadge(replicaSet.namespace ?? "", context: context)
              Text(String(WorkloadLogic.pods(ownedBy: replicaSet.id, in: pods.items).count))
              AgeText(creationTimestamp: replicaSet.metadata.creationTimestamp)
              ObjectMenu(items: ReplicaSetsResources.kind.menu(for: replicaSet, context: context))
            }
          }
        }
        .padding(.vertical, 4)
      }
    }
    .task(id: deployment.id) {
      async let sets: Void = replicaSets.run(
        store: ReplicaSetsResources.kind.store(in: context.session), session: context.session)
      async let all: Void = pods.run(store: context.session.pods, session: context.session)
      _ = await (sets, all)
    }
  }

  /// `getReplicaSetsByOwner`: the replica sets that name the deployment by its uid.
  static func replicaSets(of deployment: Deployment, in replicaSets: [ReplicaSet]) -> [ReplicaSet] {
    replicaSets.filter { set in set.ownerReferences.contains { $0.uid == deployment.id } }
  }

  /// The order of the table: by name, namespace, creation time or the number of pods, which sorts
  /// the largest revision first, as the table of the Electron app does.
  static func sorted(_ sets: [ReplicaSet], by column: Column, podCount: (ReplicaSet) -> Int) -> [ReplicaSet] {
    switch column {
    case .name: ListSorting.sorted(sets, by: { .text($0.name) }, direction: .asc)
    case .namespace: ListSorting.sorted(sets, by: { .text($0.namespace ?? "") }, direction: .asc)
    case .age: ListSorting.sorted(sets, by: { .optional($0.metadata.creationTimestamp) }, direction: .asc)
    case .pods: ListSorting.sorted(sets, by: { .number(Double(podCount($0))) }, direction: .desc)
    }
  }
}
