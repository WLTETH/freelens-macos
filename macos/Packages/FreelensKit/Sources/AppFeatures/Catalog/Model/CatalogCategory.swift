/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import DesignSystem
import SwiftUI

/// A category of the catalog, as `CatalogCategory` declares it: the group and the kind of its
/// entities, the versions it reads, its name and its icon.
public struct CatalogCategory: Identifiable, Sendable {
  public var group: String
  public var kind: String
  /// The name in the catalog menu and the header of the list.
  public var name: String
  /// The `icon` of the metadata: the name of a Material icon or an SVG image.
  public var icon: String
  /// The versions, such as `v1alpha1`, of the entities the category reads.
  public var versions: [String]
  /// The columns of the list of the category, which replace Source, Labels and Status. Name stays.
  public var displayColumns: [CatalogColumn]?
  /// An SF Symbol that stands for `icon`, for an icon that the app draws as a symbol.
  public var systemImage: String?

  public init(
    group: String, kind: String, name: String, icon: String, versions: [String] = ["v1alpha1"],
    displayColumns: [CatalogColumn]? = nil, systemImage: String? = nil
  ) {
    self.group = group
    self.kind = kind
    self.name = name
    self.icon = icon
    self.versions = versions
    self.displayColumns = displayColumns
    self.systemImage = systemImage
  }

  /// `<group>/<kind>`, as `getId()` builds it.
  public var id: String { "\(group)/\(kind)" }

  public var key: CatalogCategoryKey { CatalogCategoryKey(group: group, kind: kind) }

  /// The icon as the views show it.
  public var resolvedIcon: CatalogCategoryIcon {
    if let systemImage {
      return .symbol(systemImage)
    }
    if icon.trimmingPrefix(while: \.isWhitespace).hasPrefix("<") {
      return .svg(icon)
    }
    return .symbol(MaterialSymbol.symbol(for: icon))
  }

  /// Whether the category reads `entity`, as `getItemsForCategory` matches it: the kind and one
  /// of the versions of the group.
  public func reads(_ entity: CatalogEntitySummary) -> Bool {
    entity.kind == kind && versions.contains { "\(group)/\($0)" == entity.apiVersion }
  }

  /// The id of the table of the category, as the Electron catalog names it: the name with its
  /// first space removed.
  public var tableId: String {
    guard let space = name.firstIndex(of: " ") else { return "catalog-items-\(name)" }
    var name = name
    name.remove(at: space)
    return "catalog-items-\(name)"
  }
}

/// A column of the catalog list, as `CategoryColumnRegistration` declares it.
public struct CatalogColumn: Identifiable, Sendable {
  public var id: String
  public var title: String
  /// Orders the columns: the lowest comes first. The Electron default is 50.
  public var priority: Double
  /// The text of a cell.
  public var value: @MainActor @Sendable (CatalogEntitySummary) -> String
  /// The value the column sorts by. `nil` makes the column not sortable.
  public var sortKey: (@Sendable (CatalogEntitySummary) -> SortKey)?
  /// The texts that the search looks at. `nil` leaves the column out of the search.
  public var searchFilter: (@Sendable (CatalogEntitySummary) -> [String])?

  public init(
    id: String, title: String, priority: Double = 50,
    sortKey: (@Sendable (CatalogEntitySummary) -> SortKey)? = nil,
    searchFilter: (@Sendable (CatalogEntitySummary) -> [String])? = nil,
    value: @escaping @MainActor @Sendable (CatalogEntitySummary) -> String
  ) {
    self.id = id
    self.title = title
    self.priority = priority
    self.value = value
    self.sortKey = sortKey
    self.searchFilter = searchFilter
  }
}

/// An item of the add menu of a category, as `CatalogEntityAddMenu`.
public struct CatalogAddMenuItem: Identifiable {
  public var id: String { title }
  public var title: String
  /// The name of a Material icon.
  public var icon: String
  /// The action a click on the add button runs without opening the menu.
  public var isDefault: Bool
  public var action: @MainActor () -> Void

  public init(title: String, icon: String, isDefault: Bool = false, action: @escaping @MainActor () -> Void) {
    self.title = title
    self.icon = icon
    self.isDefault = isDefault
    self.action = action
  }
}

/// An item of the context menu of an entity, as `CatalogEntityContextMenu`.
public struct CatalogEntityMenuItem: Identifiable {
  public var id: String { title }
  public var title: String
  /// The name of a Material icon. The toolbar of the details shows only the items with one.
  public var icon: String?
  /// A question the user confirms before the action runs.
  public var confirmMessage: String?
  public var action: @MainActor () -> Void

  public init(
    title: String, icon: String? = nil, confirmMessage: String? = nil, action: @escaping @MainActor () -> Void
  ) {
    self.title = title
    self.icon = icon
    self.confirmMessage = confirmMessage
    self.action = action
  }
}

/// A section that a feature adds to the details of the entities of a kind, as
/// `CatalogEntityDetailRegistration`.
public struct CatalogDetailItem {
  public var kind: String
  public var apiVersions: Set<String>
  public var orderNumber: Double
  public var content: @MainActor (CatalogEntitySummary) -> AnyView

  public init(
    kind: String, apiVersions: Set<String>, orderNumber: Double = 50,
    content: @escaping @MainActor (CatalogEntitySummary) -> AnyView
  ) {
    self.kind = kind
    self.apiVersions = apiVersions
    self.orderNumber = orderNumber
    self.content = content
  }
}
