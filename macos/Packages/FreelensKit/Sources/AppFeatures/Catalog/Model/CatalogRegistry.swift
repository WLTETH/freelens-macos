/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation
import Observation
import SwiftUI

/// The categories of the catalog and what features and extensions add to them: filters, columns,
/// add menu items, context menu items and detail sections. It does for the native app what
/// `CatalogCategoryRegistry`, the events of each `CatalogCategory` and the injection tokens of
/// the catalog do in the renderer.
///
/// Each `add` returns an action that takes the registration back.
@MainActor
@Observable
public final class CatalogRegistry {
  private struct Entry<Value> {
    let id = UUID()
    let categoryId: String?
    let value: Value
  }

  public private(set) var categories: [CatalogCategory] = []
  private var categoryFilters: [Entry<(CatalogCategory) -> Bool>] = []
  private var entityFilters: [Entry<(CatalogEntitySummary) -> Bool>] = []
  private var addMenus: [Entry<() -> [CatalogAddMenuItem]>] = []
  private var addMenuFilters: [Entry<(CatalogAddMenuItem) -> Bool>] = []
  private var entityMenus: [Entry<(CatalogEntitySummary) -> [CatalogEntityMenuItem]>] = []
  private var categoryMenus: [Entry<(CatalogEntitySummary) -> [CatalogEntityMenuItem]>] = []
  private var columns: [Entry<CatalogColumn>] = []
  private var detailItems: [Entry<CatalogDetailItem>] = []

  /// Runs after the categories change, so that the shell shows their icons.
  @ObservationIgnored var onCategoriesChange: (@MainActor ([CatalogCategory]) -> Void)?

  public init() {}

  // MARK: Categories

  /// Adds a category. A category with the same group and kind as one already there is not added,
  /// as `CatalogCategoryRegistry.add` refuses it.
  @discardableResult
  public func add(_ category: CatalogCategory) -> @MainActor () -> Void {
    guard !categories.contains(where: { $0.id == category.id }) else { return {} }
    categories.append(category)
    onCategoriesChange?(categories)
    return { [weak self] in
      guard let self else { return }
      self.categories.removeAll { $0.id == category.id }
      self.onCategoriesChange?(self.categories)
    }
  }

  /// Shows only the categories for which `filter` is true, as `addCatalogCategoryFilter`.
  @discardableResult
  public func addCategoryFilter(_ filter: @escaping (CatalogCategory) -> Bool) -> @MainActor () -> Void {
    let entry = Entry(categoryId: nil, value: filter)
    categoryFilters.append(entry)
    return { [weak self] in self?.categoryFilters.removeAll { $0.id == entry.id } }
  }

  /// The categories the catalog menu shows.
  public var filteredCategories: [CatalogCategory] {
    categories.filter { category in categoryFilters.allSatisfy { $0.value(category) } }
  }

  public func category(id: String) -> CatalogCategory? {
    categories.first { $0.id == id }
  }

  /// The category of an entity, by the group of its `apiVersion` and its kind.
  public func category(for entity: CatalogEntitySummary) -> CatalogCategory? {
    let key = CatalogCategoryKey(apiVersion: entity.apiVersion, kind: entity.kind)
    return categories.first { $0.key == key }
  }

  // MARK: Entities

  /// Shows only the entities for which `filter` is true, as `addCatalogFilter`.
  @discardableResult
  public func addEntityFilter(_ filter: @escaping (CatalogEntitySummary) -> Bool) -> @MainActor () -> Void {
    let entry = Entry(categoryId: nil, value: filter)
    entityFilters.append(entry)
    return { [weak self] in self?.entityFilters.removeAll { $0.id == entry.id } }
  }

  /// The entities the catalog shows: those of a category whose version it reads, as the renderer
  /// makes an entity only for such data, and that every filter lets through.
  public func filteredEntities(_ entities: some Sequence<CatalogEntitySummary>) -> [CatalogEntitySummary] {
    entities.filter { entity in
      categories.contains { $0.reads(entity) } && entityFilters.allSatisfy { $0.value(entity) }
    }
  }

  // MARK: Add menu

  /// Adds items to the add menu of a category, as a listener of its `catalogAddMenu` event.
  @discardableResult
  public func addAddMenu(
    categoryId: String, items: @escaping () -> [CatalogAddMenuItem]
  ) -> @MainActor () -> Void {
    let entry = Entry(categoryId: categoryId, value: items)
    addMenus.append(entry)
    return { [weak self] in self?.addMenus.removeAll { $0.id == entry.id } }
  }

  /// Shows only the add menu items of a category for which `filter` is true, as `addMenuFilter`.
  @discardableResult
  public func addAddMenuFilter(
    categoryId: String, filter: @escaping (CatalogAddMenuItem) -> Bool
  ) -> @MainActor () -> Void {
    let entry = Entry(categoryId: categoryId, value: filter)
    addMenuFilters.append(entry)
    return { [weak self] in self?.addMenuFilters.removeAll { $0.id == entry.id } }
  }

  /// The items of the add button of a category.
  public func addMenuItems(for category: CatalogCategory) -> [CatalogAddMenuItem] {
    let items = addMenus.filter { $0.categoryId == category.id }.flatMap { $0.value() }
    let filters = addMenuFilters.filter { $0.categoryId == category.id }
    return items.filter { item in filters.allSatisfy { $0.value(item) } }
  }

  // MARK: Context menu

  /// Adds the items an entity of a kind offers itself, as its `onContextMenuOpen` method. These
  /// come before the items of its category.
  @discardableResult
  public func addEntityMenu(
    categoryId: String, items: @escaping (CatalogEntitySummary) -> [CatalogEntityMenuItem]
  ) -> @MainActor () -> Void {
    let entry = Entry(categoryId: categoryId, value: items)
    entityMenus.append(entry)
    return { [weak self] in self?.entityMenus.removeAll { $0.id == entry.id } }
  }

  /// Adds items to the context menu of the entities of a category, as a listener of its
  /// `contextMenuOpen` event.
  @discardableResult
  public func addContextMenu(
    categoryId: String, items: @escaping (CatalogEntitySummary) -> [CatalogEntityMenuItem]
  ) -> @MainActor () -> Void {
    let entry = Entry(categoryId: categoryId, value: items)
    categoryMenus.append(entry)
    return { [weak self] in self?.categoryMenus.removeAll { $0.id == entry.id } }
  }

  /// The context menu items of an entity, as `visitEntityContextMenu` collects them: those of the
  /// entity, then those of its category.
  public func contextMenuItems(for entity: CatalogEntitySummary) -> [CatalogEntityMenuItem] {
    guard let category = category(for: entity) else { return [] }
    let own = entityMenus.filter { $0.categoryId == category.id }.flatMap { $0.value(entity) }
    let fromCategory = categoryMenus.filter { $0.categoryId == category.id }.flatMap { $0.value(entity) }
    return own + fromCategory
  }

  // MARK: Columns and details

  /// Adds a column to the list of a category, as `additionalCategoryColumns`.
  @discardableResult
  public func addColumn(categoryId: String, column: CatalogColumn) -> @MainActor () -> Void {
    let entry = Entry(categoryId: categoryId, value: column)
    columns.append(entry)
    return { [weak self] in self?.columns.removeAll { $0.id == entry.id } }
  }

  /// The columns added to the list of a category, in the order they were added.
  public func addedColumns(for category: CatalogCategory) -> [CatalogColumn] {
    columns.filter { $0.categoryId == category.id }.map(\.value)
  }

  /// Adds a section to the details of the entities of a kind, as `catalogEntityDetailItems`.
  @discardableResult
  public func addDetailItem(_ item: CatalogDetailItem) -> @MainActor () -> Void {
    let entry = Entry(categoryId: nil, value: item)
    detailItems.append(entry)
    return { [weak self] in self?.detailItems.removeAll { $0.id == entry.id } }
  }

  /// The sections of the details of `entity`, by their order number.
  public func detailItems(for entity: CatalogEntitySummary) -> [CatalogDetailItem] {
    let items = detailItems.map(\.value).enumerated().filter { _, item in
      item.kind == entity.kind && item.apiVersions.contains(entity.apiVersion)
    }
    return items.sorted { left, right in
      left.element.orderNumber != right.element.orderNumber
        ? left.element.orderNumber < right.element.orderNumber : left.offset < right.offset
    }.map(\.element)
  }
}
