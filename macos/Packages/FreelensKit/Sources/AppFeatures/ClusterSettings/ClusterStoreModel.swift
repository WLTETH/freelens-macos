/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation
import SidecarClient

/// The state of `lens-cluster-store`, as the core store of the Electron main process syncs it:
/// `{ clusters: ClusterModel[] }`. Every change goes through the whole value, so a key that this
/// type does not know stays as it was.
public struct ClusterStoreModel: Equatable, Sendable {
  var root: JSONValue

  public init(json: JSONValue = .object([:])) {
    root = json
  }

  var json: JSONValue { root }

  private var clusters: [JSONValue] {
    if case .array(let items)? = root["clusters"] { items } else { [] }
  }

  private func index(of id: String) -> Int? {
    clusters.firstIndex { $0["id"]?.stringValue == id }
  }

  public func contains(_ id: String) -> Bool { index(of: id) != nil }

  public func kubeConfigPath(of id: String) -> String? {
    index(of: id).flatMap { clusters[$0]["kubeConfigPath"]?.stringValue }
  }

  public func contextName(of id: String) -> String? {
    index(of: id).flatMap { clusters[$0]["contextName"]?.stringValue }
  }

  public func preferences(of id: String) -> ClusterPreferences? {
    index(of: id).map { ClusterPreferences(json: clusters[$0]["preferences"]) }
  }

  public func accessibleNamespaces(of id: String) -> [String] {
    guard let index = index(of: id), case .array(let items)? = clusters[index]["accessibleNamespaces"] else {
      return []
    }
    return items.compactMap(\.stringValue)
  }

  /// Changes the preferences of a cluster. It does nothing for a cluster that is not in the store.
  public mutating func updatePreferences(of id: String, _ change: (inout ClusterPreferences) -> Void) {
    update(id) { cluster in
      var preferences = ClusterPreferences(json: cluster["preferences"])
      change(&preferences)
      cluster["preferences"] = preferences.json
    }
  }

  public mutating func setAccessibleNamespaces(of id: String, _ namespaces: [String]) {
    update(id) { $0["accessibleNamespaces"] = .array(namespaces.map(JSONValue.string)) }
  }

  private mutating func update(_ id: String, _ change: (inout [String: JSONValue]) -> Void) {
    guard let index = index(of: id), case .object(var cluster) = clusters[index],
      case .object(var members) = root
    else { return }
    change(&cluster)
    var items = clusters
    items[index] = .object(cluster)
    members["clusters"] = .array(items)
    root = .object(members)
  }
}
