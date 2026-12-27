/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import DesignSystem
import Foundation
import KubeKit
import SwiftUI

/// The limit ranges of a cluster: the list at `/limitranges` (`LimitRanges`) and the details of a
/// limit range (`LimitRangeDetails`).
@MainActor
enum LimitRangesResources {
  static let path = "/limitranges"

  static var registrations: [ClusterResourceRegistration] {
    [.list(path, list)]
  }

  enum Column {
    static let name = "name"
    static let namespace = "namespace"
    static let age = "age"
  }

  static var kind: ResourceKind<LimitRange> {
    ResourceKind(LimitRange.self, details: { range, _ in AnyView(LimitRangeDetailsSection(range: range)) })
  }

  static var list: ResourceList<LimitRange> {
    ResourceList(
      kind: kind, title: "Limit Ranges", tableId: "configuration_limitranges",
      searchFilters: [{ [$0.name] }, { [$0.namespace ?? ""] }], isConfigurable: true, columns: columns)
  }

  static func columns(_ context: ResourceContext) -> [ResourceColumn<LimitRange>] {
    [
      .text(id: Column.name, title: "Name", minWidth: 120, idealWidth: 240) { $0.name },
      ResourceColumn(
        id: Column.namespace, title: "Namespace", minWidth: 80, idealWidth: 140, sortKey: { .text($0.namespace ?? "") }
      ) { ResourceCells.namespaceBadge($0.namespace ?? "", context: context) },
      .age(id: Column.age),
    ]
  }
}

/// The limits of one kind of object, with the badges of each resource.
struct LimitSection: Equatable {
  struct Row: Equatable {
    var resource: String
    /// `min:1`, `max:2` and so on, in the order the details list them.
    var badges: [String]
  }

  var title: String
  var rows: [Row]

  /// The resources of a container or a pod, and of a persistent volume claim.
  static let computeResources = ["cpu", "memory", "ephemeral-storage"]
  static let storageResources = ["storage"]

  /// `renderLimitDetails`: a row for each resource, with a badge for each part that sets it.
  static func rows(_ limits: [LimitRangeItem], resources: [String]) -> [Row] {
    resources.map { resource in
      let badges = limits.flatMap { limit -> [String] in
        let parts: [(String, [String: String]?)] = [
          ("min", limit.min), ("max", limit.max), ("default", limit.default),
          ("defaultRequest", limit.defaultRequest), ("maxLimitRequestRatio", limit.maxLimitRequestRatio),
        ]
        return parts.compactMap { part, values in
          guard let value = values?[resource], !value.isEmpty else { return nil }
          return "\(part):\(value)"
        }
      }
      return Row(resource: resource, badges: badges)
    }
  }

  /// The sections of the details: the container, pod and claim limits that the range has.
  static func sections(of range: LimitRange) -> [LimitSection] {
    var sections: [LimitSection] = []
    if !range.containerLimits.isEmpty {
      sections.append(
        LimitSection(title: "Container Limits", rows: rows(range.containerLimits, resources: computeResources)))
    }
    if !range.podLimits.isEmpty {
      sections.append(LimitSection(title: "Pod Limits", rows: rows(range.podLimits, resources: computeResources)))
    }
    if !range.pvcLimits.isEmpty {
      sections.append(
        LimitSection(title: "Persistent Volume Claim Limits", rows: rows(range.pvcLimits, resources: storageResources)))
    }
    return sections
  }
}

struct LimitRangeDetailsSection: View {
  let range: LimitRange

  var body: some View {
    ForEach(LimitSection.sections(of: range), id: \.title) { section in
      DetailSectionTitle(section.title, size: .subtitle)
      ForEach(section.rows, id: \.resource) { row in
        DetailRow(row.resource) {
          FlowLayout(spacing: 4) {
            ForEach(Array(row.badges.enumerated()), id: \.offset) { _, badge in
              Badge(badge)
            }
          }
        }
      }
    }
  }
}
