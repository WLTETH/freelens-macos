/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import DesignSystem

/// The columns of the catalog list, as `get-category-columns` builds them.
enum CatalogColumns {
  /// The ids of the columns whose cells the catalog draws itself.
  static let nameId = "name"
  static let labelsId = "labels"
  static let statusId = "status"

  /// Name: the avatar, the name and the hotbar pin. It sorts by name and the search finds it.
  static let name = CatalogColumn(
    id: nameId, title: "Name", priority: 0, sortKey: { .text("name=\($0.name)") }, searchFilter: { [$0.name] },
    value: { $0.name })

  /// Kind, which only Browse All shows.
  static let kind = CatalogColumn(
    id: "kind", title: "Kind", priority: 5, sortKey: { .text($0.kind) }, value: { $0.kind })

  /// Source, Labels and Status, for a category without columns of its own.
  static let defaults: [CatalogColumn] = [
    CatalogColumn(
      id: "source", title: "Source", priority: 10, sortKey: { .text($0.sourceText) },
      searchFilter: { ["source=\($0.sourceText)"] }, value: { $0.sourceText }),
    CatalogColumn(
      id: labelsId, title: "Labels", priority: 20, searchFilter: { $0.labelTexts },
      value: { $0.labelTexts.joined(separator: ", ") }),
    CatalogColumn(
      id: statusId, title: "Status", priority: 30, sortKey: { .optional($0.phase) },
      searchFilter: { [$0.phase ?? ""] }, value: { $0.phase ?? "" }),
  ]

  /// The columns of Browse All, or of the list of `category`, ordered by priority. Columns with the
  /// same priority keep their order: Name, the added columns, then the columns of the category.
  @MainActor
  static func columns(for category: CatalogCategory?, registry: CatalogRegistry) -> [CatalogColumn] {
    let all: [CatalogColumn]
    if let category {
      all = [name] + registry.addedColumns(for: category) + (category.displayColumns ?? defaults)
    } else {
      all = [kind, name] + defaults
    }
    return all.enumerated().sorted { left, right in
      left.element.priority != right.element.priority
        ? left.element.priority < right.element.priority : left.offset < right.offset
    }.map(\.element)
  }

  /// The status colors of the Electron catalog: green while connected or available, faint while
  /// disconnected, deleting or unavailable.
  static func tone(forPhase phase: String?) -> StatusTone? {
    switch phase {
    case "connected", "available": .ok
    default: nil
    }
  }

  static func isFaint(phase: String?) -> Bool {
    ["disconnected", "deleting", "unavailable"].contains(phase ?? "")
  }
}
