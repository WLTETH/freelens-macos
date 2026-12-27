/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation

/// An owner of an object, from `metadata.ownerReferences`.
public struct KubeOwnerReference: Codable, Sendable, Hashable {
  public var apiVersion: String?
  public var kind: String
  public var name: String
  public var uid: String?

  public init(apiVersion: String? = nil, kind: String, name: String, uid: String? = nil) {
    self.apiVersion = apiVersion
    self.kind = kind
    self.name = name
    self.uid = uid
  }
}

/// What the store needs of an object of the cluster. The resource models of
/// `KubeKit/Models` conform to it.
public protocol KubeObject: Codable, Sendable {
  var uid: String? { get }
  var name: String { get }
  var namespace: String? { get }
  var resourceVersion: String? { get }
  var selfLink: String? { get }
  var labels: [String: String] { get }
  var ownerReferences: [KubeOwnerReference] { get }

  /// The object as the client hands it out, as `KubeApi.parseResponse` does: `kind` and
  /// `apiVersion` set when given (the items of a list carry neither), and `metadata.selfLink`
  /// set to `selfLink` when the object has none or an empty one. A model has to implement it:
  /// the default leaves the object as it is.
  func completing(kind: String?, apiVersion: String?, selfLink: String) -> Self

  /// How the client finds the API version of the kind: `fixed` uses the version of the resource.
  /// A model declares what its TypeScript `KubeApi` checks (`KubeModel` has the same requirement).
  static var versionOptions: KubeVersionOptions { get }
}

extension KubeObject {
  public var selfLink: String? { nil }
  public var labels: [String: String] { [:] }
  public var ownerReferences: [KubeOwnerReference] { [] }
  public func completing(kind: String?, apiVersion: String?, selfLink: String) -> Self { self }
  public static var versionOptions: KubeVersionOptions { .fixed }

  /// `getId()` of the TypeScript object: the uid, or else the self link.
  public var id: String { uid ?? selfLink ?? "" }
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
    let elements = Array(self)
    // A list from the API server is mostly in order already: one pass finds out.
    if zip(elements, elements.dropFirst()).allSatisfy({ !areInIncreasingOrder($1, $0) }) { return elements }

    return elements.enumerated().sorted { lhs, rhs in
      if areInIncreasingOrder(lhs.element, rhs.element) { return true }
      if areInIncreasingOrder(rhs.element, lhs.element) { return false }
      return lhs.offset < rhs.offset
    }.map(\.element)
  }
}
