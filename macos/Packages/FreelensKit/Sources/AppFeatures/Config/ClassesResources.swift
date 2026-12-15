/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import DesignSystem
import Foundation
import KubeKit
import SwiftUI

// MARK: Priority classes

/// The priority classes of a cluster: the list at `/priorityclasses` (`PriorityClasses`) and the
/// details of a class (`PriorityClassesDetails`).
@MainActor
enum PriorityClassesResources {
  static let path = "/priorityclasses"

  static var registrations: [ClusterResourceRegistration] {
    [.list(path, list)]
  }

  enum Column {
    static let name = "name"
    static let value = "value"
    static let globalDefault = "global-default"
    static let age = "age"
  }

  static var kind: ResourceKind<PriorityClass> {
    ResourceKind(
      PriorityClass.self,
      details: { priorityClass, _ in AnyView(PriorityClassDetailsSection(priorityClass: priorityClass)) })
  }

  static var list: ResourceList<PriorityClass> {
    ResourceList(
      kind: kind, title: "Priority Classes", tableId: "configuration_priority_classes",
      searchFilters: [{ $0.searchFields }], isConfigurable: true, columns: columns)
  }

  static func columns(_ context: ResourceContext) -> [ResourceColumn<PriorityClass>] {
    [
      .text(id: Column.name, title: "Name", minWidth: 120, idealWidth: 240) { $0.name },
      ResourceColumn(
        id: Column.value, title: "Value", minWidth: 80, idealWidth: 120,
        sortKey: { $0.value.map { .number(Double($0)) } ?? .none }
      ) { ResourceCells.text(ConfigText.text($0.value)) },
      ResourceColumn(
        id: Column.globalDefault, title: "Global Default", minWidth: 80, idealWidth: 120,
        sortKey: { .text($0.globalDefaultFlag) }
      ) { Text($0.globalDefaultFlag) },
      .age(id: Column.age),
    ]
  }
}

struct PriorityClassDetailsSection: View {
  let priorityClass: PriorityClass

  var body: some View {
    DetailRow("Description", value: priorityClass.description)
    DetailRow("Value", value: ConfigText.text(priorityClass.value))
    DetailRow("Global Default", value: priorityClass.globalDefaultFlag)
  }
}

// MARK: Runtime classes

/// The runtime classes of a cluster: the list at `/runtimeclasses` (`RuntimeClasses`) and the
/// details of a class (`RuntimeClassesDetails`).
@MainActor
enum RuntimeClassesResources {
  static let path = "/runtimeclasses"

  static var registrations: [ClusterResourceRegistration] {
    [.list(path, list)]
  }

  enum Column {
    static let name = "name"
    static let handler = "handler"
    static let age = "age"
  }

  static var kind: ResourceKind<RuntimeClass> {
    ResourceKind(
      RuntimeClass.self, details: { runtimeClass, _ in AnyView(RuntimeClassDetailsSection(runtimeClass: runtimeClass)) }
    )
  }

  static var list: ResourceList<RuntimeClass> {
    ResourceList(
      kind: kind, title: "Runtime Classes", tableId: "configuration_runtime_classes",
      searchFilters: [{ $0.searchFields }], isConfigurable: true, columns: columns)
  }

  static func columns(_ context: ResourceContext) -> [ResourceColumn<RuntimeClass>] {
    [
      .text(id: Column.name, title: "Name", minWidth: 120, idealWidth: 240) { $0.name },
      .text(id: Column.handler, title: "Handler", minWidth: 120, idealWidth: 240) { $0.handler ?? "" },
      .age(id: Column.age),
    ]
  }
}

/// The tolerations table of a runtime class: sortable by key, operator, effect and seconds.
enum TolerationColumn: String, CaseIterable {
  case key, `operator`, value, effect, seconds

  var title: String { rawValue.prefix(1).uppercased() + rawValue.dropFirst() }

  /// The columns that sort; `Value` has a header with a sort name but no sort callback.
  var isSortable: Bool { self != .value }

  func text(_ toleration: Toleration) -> String {
    switch self {
    case .key: toleration.key ?? ""
    case .operator: toleration.operator ?? ""
    case .value: toleration.value ?? ""
    case .effect: toleration.effect ?? ""
    case .seconds: ConfigText.text(toleration.tolerationSeconds)
    }
  }

  func sortKey(_ toleration: Toleration) -> SortKey {
    switch self {
    case .key: .optional(toleration.key)
    case .operator: .optional(toleration.operator)
    case .effect: .optional(toleration.effect)
    case .seconds: toleration.tolerationSeconds.map { .number(Double($0)) } ?? .none
    case .value: .none
    }
  }

  /// The tolerations in the order of a sort; the order of the object when there is none.
  static func sorted(_ tolerations: [Toleration], by sort: ListSortParams) -> [Toleration] {
    guard let id = sort.sortBy, let column = TolerationColumn(rawValue: id), column.isSortable else {
      return tolerations
    }
    let direction = sort.orderBy ?? .asc
    return tolerations.enumerated().sorted { left, right in
      let result = SortKey.compare(column.sortKey(left.element), column.sortKey(right.element), direction: direction)
      return result == .orderedSame ? left.offset < right.offset : result == .orderedAscending
    }.map(\.element)
  }
}

struct RuntimeClassDetailsSection: View {
  let runtimeClass: RuntimeClass
  @State private var sort = ListSortParams()

  var body: some View {
    DetailRow("Handler", value: runtimeClass.handler)
    if !runtimeClass.podFixed.isEmpty {
      DetailRow("Pod Fixed", value: runtimeClass.podFixed)
    }
    DetailLabelsRow("Node Selector", labels: runtimeClass.nodeSelectors)
    let tolerations = runtimeClass.tolerations
    if !tolerations.isEmpty {
      ConfigToggler("Tolerations", label: String(tolerations.count)) {
        Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 6) {
          GridRow {
            ForEach(TolerationColumn.allCases, id: \.self) { column in
              if column.isSortable {
                Button {
                  sort = sort.toggled(column: column.rawValue)
                } label: {
                  HStack(spacing: 2) {
                    Text(column.title)
                    if sort.sortBy == column.rawValue {
                      Image(systemName: sort.orderBy == .desc ? "chevron.down" : "chevron.up")
                        .imageScale(.small)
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
          .foregroundStyle(.secondary)
          Divider()
          ForEach(Array(TolerationColumn.sorted(tolerations, by: sort).enumerated()), id: \.offset) { _, toleration in
            GridRow {
              ForEach(TolerationColumn.allCases, id: \.self) { Text($0.text(toleration)) }
            }
          }
        }
        .textSelection(.enabled)
        .padding(.vertical, 4)
      }
    }
  }
}

// MARK: Leases

/// The leases of a cluster: the list at `/leases` (`Leases`) and the details of a lease
/// (`LeaseDetails`).
@MainActor
enum LeasesResources {
  static let path = "/leases"

  static var registrations: [ClusterResourceRegistration] {
    [.list(path, list)]
  }

  enum Column {
    static let name = "name"
    static let namespace = "namespace"
    static let holder = "holder"
    static let age = "age"
  }

  static var kind: ResourceKind<Lease> {
    ResourceKind(Lease.self, details: { lease, _ in AnyView(LeaseDetailsSection(lease: lease)) })
  }

  static var list: ResourceList<Lease> {
    ResourceList(
      kind: kind, title: "Leases", tableId: "configuration_leases", searchFilters: [{ $0.searchFields }],
      isConfigurable: true, columns: columns)
  }

  static func columns(_ context: ResourceContext) -> [ResourceColumn<Lease>] {
    [
      .text(id: Column.name, title: "Name", minWidth: 120, idealWidth: 240) { $0.name },
      ResourceColumn(
        id: Column.namespace, title: "Namespace", minWidth: 80, idealWidth: 140, sortKey: { .text($0.namespace ?? "") }
      ) { ResourceCells.namespaceBadge($0.namespace ?? "", context: context) },
      .text(id: Column.holder, title: "Holder", minWidth: 120, idealWidth: 240) { $0.holderIdentity },
      .age(id: Column.age),
    ]
  }
}

struct LeaseDetailsSection: View {
  let lease: Lease

  var body: some View {
    DetailRow("Holder Identity", value: lease.holderIdentity)
    DetailRow("Lease Duration Seconds", value: ConfigText.text(lease.spec?.leaseDurationSeconds))
    if let transitions = lease.spec?.leaseTransitions {
      DetailRow("Lease Transitions", value: String(transitions))
    }
    if !lease.acquireTime.isEmpty {
      DetailRow("Acquire Time", value: lease.acquireTime)
    }
    DetailRow("Renew Time", value: lease.renewTime)
  }
}
