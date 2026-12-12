/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation

/// A case-insensitive substring matcher for a search query.
///
/// Besides the plain substring match, a value also matches when its text with dashes and
/// underscores removed contains the query. Separators in the query stay literal, so
/// `nginxingress` finds `nginx-ingress`, while `nginx-ingress` does not find `nginxingress`.
public struct SearchMatcher: Sendable {
  let query: String

  public init(_ search: String) {
    query = search.lowercased()
  }

  public func matches(_ value: String) -> Bool {
    let text = value.lowercased()
    if query.isEmpty || text.contains(query) {
      return true
    }
    return text.filter { $0 != "-" && $0 != "_" }.contains(query)
  }
}

/// Returns the texts of an item that a search looks at.
public typealias SearchFilter<Item> = (Item) -> [String]

public enum ListFiltering {
  /// The items that match the search in at least one text of at least one filter. An empty
  /// search, or no filters, keeps every item.
  public static func search<Item>(
    _ items: [Item], for search: String, using filters: [SearchFilter<Item>]
  ) -> [Item] {
    guard !search.isEmpty, !filters.isEmpty else {
      return items
    }
    let matcher = SearchMatcher(search)
    return items.filter { item in
      filters.contains { filter in filter(item).contains(where: matcher.matches) }
    }
  }
}

/// The line under the title of a list: the count of items, or how many of them a filter shows.
public enum ListSummary {
  public static func text(total: Int, shown: Int, isFiltered: Bool) -> String {
    if isFiltered {
      return "Filtered: \(shown) / \(total)"
    }
    return total == 1 ? "1 item" : "\(total) items"
  }
}
