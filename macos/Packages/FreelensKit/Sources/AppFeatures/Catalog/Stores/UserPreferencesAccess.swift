/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import DesignSystem
import Foundation
import SidecarClient

/// The preferences of `lens-user-store` that the catalog and the favorites read and change, in
/// the form `user-preferences/common/storage.injectable.ts` stores them.
@MainActor
public struct UserPreferencesAccess {
  public static let configName = "lens-user-store"
  let store: SyncedCoreStore
  /// The kubeconfig folder that main syncs when the user has chosen none, `~/.kube`.
  let defaultSyncPaths: [String]

  init(store: SyncedCoreStore, homeDirectory: String = NSHomeDirectory()) {
    self.store = store
    defaultSyncPaths = [(homeDirectory as NSString).appendingPathComponent(".kube")]
  }

  var preferences: JSONValue? { store.state?["preferences"] }

  /// The hidden columns of the tables, `preferences.hiddenTableColumns`.
  public var hiddenColumns: HiddenColumns {
    guard let value = preferences?["hiddenTableColumns"], let data = try? value.serialized() else {
      return HiddenColumns()
    }
    return (try? JSONDecoder().decode(HiddenColumns.self, from: data)) ?? HiddenColumns()
  }

  /// Stores the hidden columns. No hidden column at all is stored as no value.
  public func setHiddenColumns(_ hidden: HiddenColumns) {
    guard let data = try? JSONEncoder().encode(hidden), let value = try? JSONValue.parse(data) else { return }
    // `JSONValue` takes `nil` as JSON null, so the absent value is spelled out.
    let stored: JSONValue? = value.arrayValue?.isEmpty == true ? .none : .some(value)
    setPreference("hiddenTableColumns", to: stored)
  }

  /// The saved order of the top-level items of the cluster sidebar, `preferences.clusterPageMenuOrder`.
  public var clusterPageMenuOrder: [String: Double] {
    var order: [String: Double] = [:]
    for (key, value) in preferences?["clusterPageMenuOrder"]?.objectValue ?? [:] {
      if case .number(let number) = value { order[key] = number }
    }
    return order
  }

  /// The paths that main syncs kubeconfigs from.
  public var syncPaths: [String] {
    guard let entries = preferences?["syncKubeconfigEntries"]?.arrayValue else { return defaultSyncPaths }
    return entries.compactMap { $0["filePath"]?.stringValue }
  }

  /// Adds paths to the synced kubeconfigs, as `addSyncEntries` does: each path gets a new entry
  /// with no options, and the list is stored as no value while it is the default one.
  public func addSyncPaths(_ paths: [String]) {
    let stored = preferences?["syncKubeconfigEntries"]?.arrayValue
    var entries: [(path: String, value: JSONValue)] =
      stored?.compactMap { entry in
        guard let path = entry["filePath"]?.stringValue else { return nil }
        var rest = entry.objectValue ?? [:]
        rest["filePath"] = nil
        return (path, .object(rest))
      } ?? defaultSyncPaths.map { ($0, .object([:])) }
    for path in paths {
      if let index = entries.firstIndex(where: { $0.path == path }) {
        entries[index].value = .object([:])
      } else {
        entries.append((path, .object([:])))
      }
    }
    let isDefault =
      entries.count == defaultSyncPaths.count && defaultSyncPaths.allSatisfy { path in
        entries.contains { $0.path == path }
      }
    let value: JSONValue? =
      isDefault
      ? .none
      : .array(
        entries.map { entry in
          var members = entry.value.objectValue ?? [:]
          members["filePath"] = .string(entry.path)
          return .object(members)
        })
    setPreference("syncKubeconfigEntries", to: value)
  }

  private func setPreference(_ key: String, to value: JSONValue?) {
    store.update { state in
      var preferences = state["preferences"] ?? .object([:])
      preferences.set(key, to: value)
      state.set("preferences", to: preferences)
    }
  }
}
