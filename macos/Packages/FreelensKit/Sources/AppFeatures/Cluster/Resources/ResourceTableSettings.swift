/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import DesignSystem
import Foundation
import Observation

/// The sort of each table of each cluster, as `table_settings` of the frame storage keeps it
/// (`TableModel`): the Electron app keeps that storage per cluster.
@MainActor
@Observable
final class ResourceTableSettings {
  @ObservationIgnored private let defaults: UserDefaults
  private var cache: [String: [String: ListSortParams]] = [:]

  init(defaults: UserDefaults) {
    self.defaults = defaults
  }

  static func key(_ clusterId: String) -> String { "tableSettings.\(clusterId)" }

  private func stored(_ clusterId: String) -> [String: ListSortParams] {
    if let cached = cache[clusterId] { return cached }
    guard let data = defaults.data(forKey: Self.key(clusterId)),
      let params = try? JSONDecoder().decode([String: ListSortParams].self, from: data)
    else { return [:] }
    return params
  }

  /// The sort of a table: the stored one over the default of the list, as `Object.assign` merges
  /// them in `getSortParams`.
  func sort(clusterId: String, tableId: String, default fallback: ListSortParams) -> ListSortParams {
    guard let saved = stored(clusterId)[tableId] else { return fallback }
    return ListSortParams(sortBy: saved.sortBy ?? fallback.sortBy, orderBy: saved.orderBy ?? fallback.orderBy)
  }

  func setSort(_ sort: ListSortParams, clusterId: String, tableId: String) {
    var params = stored(clusterId)
    params[tableId] = sort
    cache[clusterId] = params
    if let data = try? JSONEncoder().encode(params) {
      defaults.set(data, forKey: Self.key(clusterId))
    }
  }
}

/// The search texts of the lists of the clusters, kept while the app runs (`PersistentSearchStore`).
/// Each list of a cluster has its own text for each selection of namespaces; a linked search shares
/// one text among all of them.
@MainActor
@Observable
final class ResourceSearches {
  private var values: [String: String] = [:]

  /// The key of the text (`getStorageKey` of `SearchInputUrl`).
  static func key(clusterId: String, namespaces: [String], prompt: String, isLinked: Bool) -> String {
    if isLinked { return "\(clusterId)|global:linked" }
    let scope = namespaces.isEmpty ? "all-namespaces" : namespaces.sorted().joined(separator: ",")
    return "\(clusterId)|\(scope):\(prompt.isEmpty ? "default" : prompt)"
  }

  func value(for key: String) -> String { values[key] ?? "" }

  func set(_ value: String, for key: String) { values[key] = value }
}
