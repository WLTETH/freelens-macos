/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation

/// Which namespaces a view shows. Mirrors `ClusterContext` of `packages/core` and the
/// namespaced frame context of the renderer.
public struct NamespaceFilter: Sendable, Hashable {
  /// The namespaces the cluster has, or the user may access.
  public var allNamespaces: [String]
  /// The namespaces the user selected. Empty means all.
  public var selectedNamespaces: [String]
  /// The namespaces the cluster limits the user to. Empty when there is no limit.
  public var accessibleNamespaces: [String]
  public var isGlobalWatchEnabled: Bool

  public init(
    allNamespaces: [String] = [], selectedNamespaces: [String] = [], accessibleNamespaces: [String] = [],
    isGlobalWatchEnabled: Bool = true
  ) {
    self.allNamespaces = allNamespaces
    self.selectedNamespaces = selectedNamespaces
    self.accessibleNamespaces = accessibleNamespaces
    self.isGlobalWatchEnabled = isGlobalWatchEnabled
  }

  public var contextNamespaces: [String] {
    selectedNamespaces.isEmpty ? allNamespaces : selectedNamespaces
  }

  public var hasSelectedAll: Bool {
    let selected = Set(contextNamespaces)
    return allNamespaces.count > 1 && accessibleNamespaces.isEmpty && allNamespaces.allSatisfy(selected.contains)
  }

  /// Whether listing `namespaces` is the same as listing all: one list of the whole cluster
  /// is then cheaper than one per namespace.
  public func isLoadingAll(_ namespaces: [String]) -> Bool {
    let selected = Set(namespaces)
    return allNamespaces.count > 1 && accessibleNamespaces.isEmpty && allNamespaces.allSatisfy(selected.contains)
  }

  /// The items of the selected namespaces, and the cluster-wide ones.
  public func filter<T: KubeObject>(_ items: [T]) -> [T] {
    let namespaces = Set(contextNamespaces)
    return items.filter { item in
      guard let namespace = item.namespace, !namespace.isEmpty else { return true }
      return namespaces.contains(namespace)
    }
  }
}
