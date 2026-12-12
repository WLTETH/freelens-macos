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

/// The default order of a store: by name, then namespace, then uid, so that the order
/// does not depend on the input.
public func defaultKubeOrder<T: KubeObject>(_ lhs: T, _ rhs: T) -> Bool {
  if lhs.name != rhs.name { return lhs.name < rhs.name }
  let lhsNamespace = lhs.namespace ?? ""
  let rhsNamespace = rhs.namespace ?? ""
  if lhsNamespace != rhsNamespace { return lhsNamespace < rhsNamespace }
  return (lhs.uid ?? "") < (rhs.uid ?? "")
}
