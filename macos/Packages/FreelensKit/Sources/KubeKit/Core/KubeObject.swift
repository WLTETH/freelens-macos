/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation

/// What the store needs of an object of the cluster. The resource models of
/// `KubeKit/Models` conform to it.
public protocol KubeObject: Codable, Sendable {
  var uid: String? { get }
  var name: String { get }
  var namespace: String? { get }
  var resourceVersion: String? { get }
}

private let englishLocale = Locale(identifier: "en")

/// The default order of a store, as `sortCompare` of `packages/utilities` gives it for
/// `getName()`: names compare naturally in English (`web-9` before `web-10`, `alpha` before
/// `Zeta`), and names the collation holds equal fall back to code point order. Nothing else
/// decides: equal names keep their order, which is why a sort has to be stable.
public func defaultKubeOrder<T: KubeObject>(_ lhs: T, _ rhs: T) -> Bool {
  let natural = lhs.name.compare(rhs.name, options: .numeric, range: nil, locale: englishLocale)
  if natural != .orderedSame { return natural == .orderedAscending }
  return lhs.name < rhs.name
}

extension Sequence {
  /// Sorts with `areInIncreasingOrder`, keeping the order of elements that compare equal.
  func stableSorted(by areInIncreasingOrder: (Element, Element) -> Bool) -> [Element] {
    enumerated().sorted { lhs, rhs in
      if areInIncreasingOrder(lhs.element, rhs.element) { return true }
      if areInIncreasingOrder(rhs.element, lhs.element) { return false }
      return lhs.offset < rhs.offset
    }.map(\.element)
  }
}
