/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation

/// The number of cells of a hotbar.
public let defaultHotbarCells = 12

/// An entity pinned to a hotbar cell, as `HotbarItem` in
/// `packages/core/src/features/hotbar/storage/common/types.ts` stores it.
public struct HotbarItem: Codable, Hashable, Sendable {
  public struct Entity: Codable, Hashable, Sendable {
    public var uid: String
    public var name: String
    public var source: String?
    public var shortName: String?

    public init(uid: String, name: String, source: String? = nil, shortName: String? = nil) {
      self.uid = uid
      self.name = name
      self.source = source
      self.shortName = shortName
    }
  }

  public var entity: Entity
  public var params: [String: String]?

  public init(entity: Entity, params: [String: String]? = nil) {
    self.entity = entity
    self.params = params
  }
}

/// A hotbar: a name and twelve cells, each empty or holding one entity. The operations behave as
/// those of `Hotbar` in `packages/core/src/features/hotbar/storage/common/hotbar.ts`.
public struct Hotbar: Codable, Hashable, Sendable, Identifiable {
  public var id: String
  public var name: String
  public var items: [HotbarItem?]

  public init(id: String = UUID().uuidString.lowercased(), name: String, items: [HotbarItem?]? = nil) {
    self.id = id
    self.name = name
    self.items = items ?? Array(repeating: nil, count: defaultHotbarCells)
  }

  public enum AddResult: Equatable, Sendable {
    case added
    case alreadyPinned
    /// No cell is empty. The Electron app shows an error notification.
    case full
    /// The cell index is outside the hotbar. The Electron app only logs it.
    case outOfRange
  }

  public enum RestackError: Error, Equatable {
    case invalidIndex
  }

  public var isFull: Bool { !items.contains { $0 == nil } }

  public func hasEntity(_ uid: String) -> Bool {
    items.contains { $0?.entity.uid == uid }
  }

  /// Moves the item of cell `from` to cell `to`. When `to` holds an item, the items between `to`
  /// and the closest empty cell move one cell towards it.
  public mutating func restack(from: Int, to: Int) throws(RestackError) {
    guard items.indices.contains(from), items.indices.contains(to) else { throw .invalidIndex }
    guard from != to else { return }
    let source = items[from]
    let moveDown = from < to

    items[from] = nil
    if items[to] == nil {
      items[to] = source
    } else {
      items.remove(at: closestEmptyIndex(from: to, direction: moveDown ? -1 : 1))
      items.insert(source, at: to)
    }
  }

  private func closestEmptyIndex(from start: Int, direction: Int) -> Int {
    var index = start
    while items.indices.contains(index), items[index] != nil {
      index += direction
    }
    return index
  }

  public mutating func removeEntity(_ uid: String) {
    guard let index = items.firstIndex(where: { $0?.entity.uid == uid }) else { return }
    items[index] = nil
  }

  /// Pins the entity to `cellIndex`, or to the first empty cell when it is `nil`.
  @discardableResult
  public mutating func addEntity(_ entity: HotbarItem.Entity, at cellIndex: Int? = nil) -> AddResult {
    guard !hasEntity(entity.uid) else { return .alreadyPinned }
    let item = HotbarItem(entity: entity)
    if let cellIndex {
      guard items.indices.contains(cellIndex) else { return .outOfRange }
      items[cellIndex] = item
      return .added
    }
    guard let empty = items.firstIndex(where: { $0 == nil }) else { return .full }
    items[empty] = item
    return .added
  }

  /// Removes the entity when it is pinned, and pins it otherwise.
  @discardableResult
  public mutating func toggleEntity(_ entity: HotbarItem.Entity) -> AddResult? {
    if hasEntity(entity.uid) {
      removeEntity(entity.uid)
      return nil
    }
    return addEntity(entity)
  }
}

/// All hotbars and the active one, as the hotbar store of the Electron main process keeps them
/// (`lens-hotbar-store`).
public struct HotbarStoreModel: Codable, Hashable, Sendable {
  public var hotbars: [Hotbar]
  public var activeHotbarId: String?

  public init(hotbars: [Hotbar] = [], activeHotbarId: String? = nil) {
    self.hotbars = hotbars
    self.activeHotbarId = activeHotbarId
  }

  public var activeIndex: Int? {
    guard let activeHotbarId else { return nil }
    return hotbars.firstIndex { $0.id == activeHotbarId }
  }

  public var active: Hotbar? {
    activeIndex.map { hotbars[$0] }
  }

  /// The number the hotbar selector shows: the place of the active hotbar, counted from 1.
  public var activeDisplayIndex: String {
    activeIndex.map { String($0 + 1) } ?? "??"
  }

  /// Changes the active hotbar, if there is one.
  public mutating func updateActive(_ change: (inout Hotbar) -> Void) {
    guard let index = activeIndex else { return }
    change(&hotbars[index])
  }

  public mutating func switchToNext() {
    guard !hotbars.isEmpty else { return }
    let index = (activeIndex ?? -1) + 1
    activeHotbarId = hotbars[index >= hotbars.count ? 0 : index].id
  }

  public mutating func switchToPrevious() {
    guard !hotbars.isEmpty else { return }
    let index = (activeIndex ?? -1) - 1
    activeHotbarId = hotbars[index < 0 ? hotbars.count - 1 : index].id
  }
}
