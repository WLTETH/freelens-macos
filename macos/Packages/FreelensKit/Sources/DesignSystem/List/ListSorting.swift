/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation

/// The value a list column sorts by.
///
/// Texts compare in natural order (`pod-2` before `pod-10`). A list compares element by element,
/// and the shorter list comes first when one is the start of the other. `.none` comes before every
/// other value, so that a missing value has one place in the order.
public indirect enum SortKey: Sendable, Equatable {
  case none
  case number(Double)
  case text(String)
  case list([SortKey])

  public static func date(_ date: Date?) -> SortKey {
    date.map { .number($0.timeIntervalSince1970) } ?? .none
  }

  public static func optional(_ text: String?) -> SortKey {
    text.map(SortKey.text) ?? .none
  }

  private var rank: Int {
    switch self {
    case .none: 0
    case .number: 1
    case .text: 2
    case .list: 3
    }
  }

  private static let naturalLocale = Locale(identifier: "en")

  /// Compares in a direction. Lists compare element by element in that direction, but the
  /// shorter list comes first in both directions, as the Electron app sorts them.
  public static func compare(_ left: SortKey, _ right: SortKey, direction: SortDirection) -> ComparisonResult {
    if case .list(let lhs) = left, case .list(let rhs) = right {
      for (nextLeft, nextRight) in zip(lhs, rhs) {
        let result = compare(nextLeft, nextRight, direction: direction)
        if result != .orderedSame {
          return result
        }
      }
      return lhs.count < rhs.count ? .orderedAscending : lhs.count == rhs.count ? .orderedSame : .orderedDescending
    }
    let result = compare(left, right)
    guard direction == .desc else {
      return result
    }
    switch result {
    case .orderedAscending: return .orderedDescending
    case .orderedDescending: return .orderedAscending
    case .orderedSame: return .orderedSame
    }
  }

  public static func compare(_ left: SortKey, _ right: SortKey) -> ComparisonResult {
    switch (left, right) {
    case (.none, .none):
      return .orderedSame
    case (.number(let lhs), .number(let rhs)):
      return lhs < rhs ? .orderedAscending : lhs == rhs ? .orderedSame : .orderedDescending
    case (.text(let lhs), .text(let rhs)):
      let natural = lhs.compare(rhs, options: [.numeric], range: nil, locale: naturalLocale)
      if natural != .orderedSame {
        return natural
      }
      return lhs < rhs ? .orderedAscending : lhs == rhs ? .orderedSame : .orderedDescending
    case (.list(let lhs), .list(let rhs)):
      for (nextLeft, nextRight) in zip(lhs, rhs) {
        let result = compare(nextLeft, nextRight)
        if result != .orderedSame {
          return result
        }
      }
      return lhs.count < rhs.count ? .orderedAscending : lhs.count == rhs.count ? .orderedSame : .orderedDescending
    default:
      return left.rank < right.rank ? .orderedAscending : .orderedDescending
    }
  }
}

/// The sort direction of a list, stored as `asc` or `desc` like the Electron app stores it.
public enum SortDirection: String, Codable, Sendable {
  case asc
  case desc
}

/// The column and direction a list is sorted by. Encodes as `{ "sortBy": …, "orderBy": … }`,
/// the format the stored table settings use.
public struct ListSortParams: Codable, Equatable, Sendable {
  public var sortBy: String?
  public var orderBy: SortDirection?

  public init(sortBy: String? = nil, orderBy: SortDirection? = nil) {
    self.sortBy = sortBy
    self.orderBy = orderBy
  }

  /// The params after a click on the header of `column`: a new column sorts ascending, and
  /// the same column flips between ascending and descending.
  public func toggled(column: String) -> ListSortParams {
    let sameColumn = sortBy == column
    let next: SortDirection = orderBy == nil || !sameColumn || orderBy == .desc ? .asc : .desc
    return ListSortParams(sortBy: column, orderBy: next)
  }
}

public enum ListSorting {
  /// Sorts by a key. Items with equal keys keep the order they had.
  public static func sorted<Item>(
    _ items: [Item], by key: (Item) -> SortKey, direction: SortDirection
  ) -> [Item] {
    let keyed = items.enumerated().map { (offset: $0.offset, key: key($0.element)) }
    let order = keyed.sorted { left, right in
      let result = SortKey.compare(left.key, right.key, direction: direction)
      return result == .orderedSame ? left.offset < right.offset : result == .orderedAscending
    }
    return order.map { items[$0.offset] }
  }
}
