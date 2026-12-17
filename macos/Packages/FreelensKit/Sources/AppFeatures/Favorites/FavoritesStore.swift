/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation
import SidecarClient

/// A pinned item of the cluster sidebar, as `FavoriteItem` of `freelens-favorites-store`.
public struct FavoriteItem: Hashable, Sendable, Identifiable {
  public enum Kind: String, Sendable {
    case `static`
    case crd
  }

  public var id: String
  public var type: Kind
  public var title: String
  public var order: Double

  init?(json: JSONValue) {
    guard let id = json["id"]?.stringValue else { return nil }
    self.id = id
    type = json["type"]?.stringValue.flatMap(Kind.init(rawValue:)) ?? .static
    title = json["title"]?.stringValue ?? id
    if case .number(let order) = json["order"] {
      self.order = order
    } else {
      order = 0
    }
  }

  init(id: String, type: Kind, title: String, order: Double) {
    self.id = id
    self.type = type
    self.title = title
    self.order = order
  }

  var json: JSONValue {
    ["id": .string(id), "type": .string(type.rawValue), "title": .string(title), "order": .number(order)]
  }
}

/// The favorites of the cluster sidebar, as `FavoritesStore` of the renderer.
@MainActor
public struct FavoritesStore {
  public static let configName = "freelens-favorites-store"
  /// The id of the Favorites item of the sidebar.
  public static let sidebarItemId = "sidebar-item-favorites"
  /// The prefix of the ids of the copies of the favorites under Favorites.
  static let clonePrefix = "favorite-"
  /// The ids of the items of custom resources start with this.
  static let customResourcePrefix = "sidebar-item-custom-resource-group"

  let store: SyncedCoreStore

  /// The favorites by their order.
  public var items: [FavoriteItem] {
    let items = (store.state?["items"]?.arrayValue ?? []).compactMap(FavoriteItem.init(json:))
    return items.enumerated().sorted { left, right in
      left.element.order != right.element.order ? left.element.order < right.element.order : left.offset < right.offset
    }.map(\.element)
  }

  public var useShortNames: Bool {
    store.state?["useShortNames"]?.boolValue ?? true
  }

  /// The highest order of a favorite, and at least 10.
  var highestOrder: Double {
    items.reduce(10) { max($0, $1.order) }
  }

  /// Joins the id of a pinned item to the id of a child it keeps, in the id of the copy of the child.
  static let childSeparator = " > "

  /// The id of the item a copy under Favorites shows, or `id` itself for an item that is no copy.
  static func originalId(_ id: String) -> String {
    let last = id.range(of: childSeparator, options: .backwards).map { String(id[$0.upperBound...]) } ?? id
    return last.hasPrefix(clonePrefix) ? String(last.dropFirst(clonePrefix.count)) : last
  }

  public func has(_ id: String) -> Bool {
    let original = Self.originalId(id)
    return items.contains { $0.id == original }
  }

  public func setUseShortNames(_ value: Bool) {
    save(items: items, useShortNames: value)
  }

  /// Pins an item, with a title that names its parent, or its grandparent when it has one, such
  /// as `Workloads - Pods`.
  public func add(_ item: SidebarItemRegistration, type: FavoriteItem.Kind, allItems: [SidebarItemRegistration]) {
    guard !has(Self.originalId(item.id)) else { return }
    let parentId = item.parentId ?? Self.sidebarItemId
    let parent = allItems.first { $0.id == parentId }
    let grandparent = parent?.parentId.flatMap { id in allItems.first { $0.id == id } }
    let prefix = grandparent?.title ?? parent?.title
    let title = prefix.map { "\($0) - \(item.title)" } ?? item.title
    let favorite = FavoriteItem(
      id: item.id, type: type, title: title.isEmpty ? item.id : title, order: highestOrder + 10)
    save(items: items + [favorite], useShortNames: useShortNames)
  }

  public func remove(_ id: String) {
    let original = Self.originalId(id)
    var items = items
    guard let index = items.firstIndex(where: { $0.id == original }) else { return }
    items.remove(at: index)
    save(items: items, useShortNames: useShortNames)
  }

  /// Pins or unpins an item of the sidebar. The type is `crd` for a custom resource.
  public func toggle(_ item: SidebarItemRegistration, allItems: [SidebarItemRegistration]) {
    // A copy under Favorites pins or unpins the item it shows.
    let originalId = Self.originalId(item.id)
    let item = allItems.first { $0.id == originalId } ?? item
    if has(item.id) {
      remove(item.id)
    } else {
      add(item, type: item.id.contains(Self.customResourcePrefix) ? .crd : .static, allItems: allItems)
    }
  }

  /// Moves a favorite, and numbers the favorites again from 20 in steps of 10.
  public func reorder(from start: Int, to end: Int) {
    var items = items
    guard start != end, start >= 0, end >= 0, start < items.count, end < items.count else { return }
    let moved = items.remove(at: start)
    items.insert(moved, at: end)
    for index in items.indices {
      items[index].order = Double((index + 2) * 10)
    }
    save(items: items, useShortNames: useShortNames)
  }

  private func save(items: [FavoriteItem], useShortNames: Bool) {
    store.update { state in
      state.set("items", to: .array(items.map(\.json)))
      state.set("useShortNames", to: .bool(useShortNames))
    }
  }
}
