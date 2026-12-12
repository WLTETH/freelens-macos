/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import SwiftUI

/// One column of a list.
public struct ListColumn<Item>: Identifiable {
  /// Identifies the column in the stored sort and hidden-column settings.
  public let id: String
  public var title: String
  /// Another column this one hides and shows with. Such a column has no entry of its own in the
  /// Columns menu.
  public var showWithColumn: String?
  public var minWidth: CGFloat?
  public var idealWidth: CGFloat?
  public var maxWidth: CGFloat?
  /// The value the column sorts by. `nil` makes the column not sortable.
  public var sortKey: (@Sendable (Item) -> SortKey)?
  let content: (Item) -> AnyView

  public init<Content: View>(
    id: String, title: String, showWithColumn: String? = nil, minWidth: CGFloat? = nil, idealWidth: CGFloat? = nil,
    maxWidth: CGFloat? = nil, sortKey: (@Sendable (Item) -> SortKey)? = nil,
    @ViewBuilder content: @escaping (Item) -> Content
  ) {
    self.id = id
    self.title = title
    self.showWithColumn = showWithColumn
    self.minWidth = minWidth
    self.idealWidth = idealWidth
    self.maxWidth = maxWidth
    self.sortKey = sortKey
    self.content = { AnyView(content($0)) }
  }

  var comparatorKey: @Sendable (Item) -> SortKey {
    sortKey ?? { _ in .none }
  }

  /// A column that shows a text and sorts by it.
  public static func text(
    id: String, title: String, showWithColumn: String? = nil, minWidth: CGFloat? = nil, idealWidth: CGFloat? = nil,
    maxWidth: CGFloat? = nil, sortable: Bool = true, value: @escaping @Sendable (Item) -> String
  ) -> ListColumn {
    let sortKey: (@Sendable (Item) -> SortKey)? = sortable ? { @Sendable item in SortKey.text(value(item)) } : nil
    return ListColumn(
      id: id, title: title, showWithColumn: showWithColumn, minWidth: minWidth, idealWidth: idealWidth,
      maxWidth: maxWidth, sortKey: sortKey
    ) { item in
      Text(value(item)).lineLimit(1).truncationMode(.tail)
    }
  }
}

/// Compares two rows by the sort key of one column, for `Table`.
public struct ColumnComparator<Item>: SortComparator {
  public let columnId: String
  public var order: SortOrder
  let key: @Sendable (Item) -> SortKey

  public init(columnId: String, order: SortOrder = .forward, key: @escaping @Sendable (Item) -> SortKey) {
    self.columnId = columnId
    self.order = order
    self.key = key
  }

  public func compare(_ lhs: Item, _ rhs: Item) -> ComparisonResult {
    let result = SortKey.compare(key(lhs), key(rhs))
    guard order == .reverse else {
      return result
    }
    switch result {
    case .orderedAscending: return .orderedDescending
    case .orderedDescending: return .orderedAscending
    case .orderedSame: return .orderedSame
    }
  }

  public static func == (lhs: ColumnComparator, rhs: ColumnComparator) -> Bool {
    lhs.columnId == rhs.columnId && lhs.order == rhs.order
  }

  public func hash(into hasher: inout Hasher) {
    hasher.combine(columnId)
    hasher.combine(order)
  }
}

/// What a list shows while it has no rows.
public enum ListLoadState: Equatable, Sendable {
  case loading
  case loaded
  case failed(message: String = "Failed to load items")
}
