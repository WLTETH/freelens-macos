/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import DesignSystem
import Foundation
import KubeKit
import SwiftUI

/// The pod disruption budgets of a cluster: the list at `/poddisruptionbudgets`
/// (`PodDisruptionBudgets`) and the details of a budget (`PodDisruptionBudgetDetails`).
@MainActor
enum PodDisruptionBudgetsResources {
  static let path = "/poddisruptionbudgets"

  static var registrations: [ClusterResourceRegistration] {
    [.list(path, list)]
  }

  enum Column {
    static let name = "name"
    static let namespace = "namespace"
    static let minAvailable = "min-available"
    static let maxUnavailable = "max-unavailable"
    static let currentHealthy = "current-healthy"
    static let desiredHealthy = "desired-healthy"
    static let age = "age"
  }

  static var kind: ResourceKind<PodDisruptionBudget> {
    ResourceKind(
      PodDisruptionBudget.self, details: { budget, _ in AnyView(PodDisruptionBudgetDetailsSection(budget: budget)) })
  }

  static var list: ResourceList<PodDisruptionBudget> {
    ResourceList(
      kind: kind, title: "Pod Disruption Budgets", tableId: "configuration_distribution_budgets",
      searchFilters: [{ $0.searchFields }], isConfigurable: true, columns: columns)
  }

  static func columns(_ context: ResourceContext) -> [ResourceColumn<PodDisruptionBudget>] {
    [
      .text(id: Column.name, title: "Name", minWidth: 120, idealWidth: 240) { $0.name },
      ResourceColumn(
        id: Column.namespace, title: "Namespace", minWidth: 80, idealWidth: 140, sortKey: { .text($0.namespace ?? "") }
      ) { ResourceCells.namespaceBadge($0.namespace ?? "", context: context) },
      ResourceColumn(
        id: Column.minAvailable, title: "Min Available", minWidth: 80, idealWidth: 110,
        sortKey: { .text($0.minAvailable) }
      ) { Text($0.minAvailable) },
      ResourceColumn(
        id: Column.maxUnavailable, title: "Max Unavailable", minWidth: 80, idealWidth: 120,
        sortKey: { .text($0.maxUnavailable) }
      ) { Text($0.maxUnavailable) },
      ResourceColumn(
        id: Column.currentHealthy, title: "Current Healthy", minWidth: 80, idealWidth: 120,
        sortKey: { .number(Double($0.currentHealthy)) }
      ) { Text(String($0.currentHealthy)) },
      ResourceColumn(
        id: Column.desiredHealthy, title: "Desired Healthy", minWidth: 80, idealWidth: 120,
        sortKey: { .number(Double($0.desiredHealthy)) }
      ) { Text(String($0.desiredHealthy)) },
      .age(id: Column.age),
    ]
  }
}

struct PodDisruptionBudgetDetailsSection: View {
  let budget: PodDisruptionBudget

  var body: some View {
    DetailLabelsRow("Selector", labels: budget.selectors)
    DetailRow("Min Available", value: budget.minAvailable)
    DetailRow("Max Unavailable", value: budget.maxUnavailable)
    DetailRow("Current Healthy", value: String(budget.currentHealthy))
    DetailRow("Desired Healthy", value: String(budget.desiredHealthy))
    ConfigConditionsRow(conditions: budget.status?.conditions ?? [])
  }
}
