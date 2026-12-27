/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation

/// An item that a feature registers for the sidebar of a cluster, as `SidebarItemRegistration` in
/// `packages/cluster-sidebar/src/tokens.ts`.
public struct SidebarItemRegistration: Identifiable {
  public var id: String
  public var parentId: String?
  public var title: String
  public var systemImage: String?
  public var action: @MainActor () -> Void
  public var isActive: Bool?
  public var isVisible: Bool?
  /// Leaves a visible item out of the tree. It stays an item for the command palette and the
  /// favorites.
  public var isHiddenInTree: Bool?
  public var orderNumber: Double?
  /// The key of the saved order that places a top-level item. Defaults to the id.
  public var orderKey: String?
  /// Orders the items that share an `orderKey` among themselves.
  public var orderNumberInBlock: Double?

  public init(
    id: String, parentId: String? = nil, title: String, systemImage: String? = nil, orderNumber: Double? = nil,
    orderKey: String? = nil, orderNumberInBlock: Double? = nil, isActive: Bool? = nil, isVisible: Bool? = nil,
    isHiddenInTree: Bool? = nil, action: @escaping @MainActor () -> Void
  ) {
    self.id = id
    self.parentId = parentId
    self.title = title
    self.systemImage = systemImage
    self.orderNumber = orderNumber
    self.orderKey = orderKey
    self.orderNumberInBlock = orderNumberInBlock
    self.isActive = isActive
    self.isVisible = isVisible
    self.isHiddenInTree = isHiddenInTree
    self.action = action
  }
}

/// An item of the sidebar tree, with the state it takes from its children.
public struct SidebarNode: Identifiable {
  public let registration: SidebarItemRegistration
  public let children: [SidebarNode]
  public let isActive: Bool
  public let isVisible: Bool
  public let isHiddenInTree: Bool

  public var id: String { registration.id }
  public var orderKey: String { registration.orderKey ?? registration.id }

  /// Whether the tree shows the item.
  public var isShownInTree: Bool { isVisible && !isHiddenInTree }

  /// Whether a click opens the children rather than running the item.
  public var isExpandable: Bool { children.contains { $0.isShownInTree } }
}

public enum SidebarTree {
  /// Builds the tree as `sidebar-items.injectable.ts` of `packages/cluster-sidebar` does: a
  /// parent is visible when a child is, hidden in the tree when no visible child is shown, and
  /// active when a child is. The items are sorted by `orderNumber`; the items that share an
  /// `orderKey` stay together in the place of the first one, ordered by `orderNumberInBlock`; the
  /// order of registration decides the rest.
  public static func build(_ registrations: [SidebarItemRegistration], parentId: String? = nil) -> [SidebarNode] {
    let nodes = registrations.filter { $0.parentId == parentId }.map { registration in
      let children = build(registrations, parentId: registration.id)
      if children.isEmpty {
        return SidebarNode(
          registration: registration, children: [], isActive: registration.isActive ?? false,
          isVisible: registration.isVisible ?? true, isHiddenInTree: registration.isHiddenInTree ?? false)
      }
      return SidebarNode(
        registration: registration, children: children, isActive: children.contains { $0.isActive },
        isVisible: children.contains { $0.isVisible }, isHiddenInTree: !children.contains { $0.isShownInTree })
    }

    let placed = nodes.enumerated().map { index, node in
      (node: node, index: index, block: nodes.firstIndex { $0.orderKey == node.orderKey } ?? index)
    }
    return placed.sorted { left, right in
      let leftOrder = left.node.registration.orderNumber ?? Double(Int.max)
      let rightOrder = right.node.registration.orderNumber ?? Double(Int.max)
      if leftOrder != rightOrder { return leftOrder < rightOrder }
      if left.block != right.block { return left.block < right.block }
      let leftInBlock = left.node.registration.orderNumberInBlock ?? .infinity
      let rightInBlock = right.node.registration.orderNumberInBlock ?? .infinity
      if leftInBlock != rightInBlock { return leftInBlock < rightInBlock }
      return left.index < right.index
    }.map(\.node)
  }

  /// The saved order after a drag of the item with key `dragged` onto the item with key `target`,
  /// as `saveOrderInfo` in `sidebar-hook.tsx` computes it: the keys move by name, keys that the
  /// saved order lacks come last in the order of `items`, and the numbers are 10, 20, 30 and so
  /// on. `nil` when nothing moves.
  public static func order(
    moving dragged: String, onto target: String, items: [String], saved: [String: Double]
  ) -> [String: Double]? {
    guard dragged != target else { return nil }
    var keys = saved.sorted { $0.value < $1.value }.map(\.key)
    for key in items where !keys.contains(key) {
      keys.append(key)
    }
    guard let from = keys.firstIndex(of: dragged), let to = keys.firstIndex(of: target) else { return nil }
    keys.remove(at: from)
    keys.insert(dragged, at: to)
    return Dictionary(uniqueKeysWithValues: keys.enumerated().map { ($1, Double(($0 + 1) * 10)) })
  }
}
