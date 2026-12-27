/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import AppKit
import DesignSystem
import SwiftUI

/// The catalog page: the entities of the active category, or of all categories for Browse All.
struct CatalogView: View {
  let feature: CatalogFeature
  let route: ShellRoute

  var body: some View {
    Group {
      if feature.activeTab != nil {
        let category = feature.activeCategory
        CatalogTable(feature: feature, category: category, tableId: category?.tableId ?? "catalog-items")
          .id(category?.id ?? CatalogFeature.browseTab)
      } else {
        Color.clear
      }
    }
    .onChange(of: route, initial: true) {
      feature.follow(route: route)
    }
  }
}

/// The table of one tab of the catalog.
///
/// A click on a row opens the entity while no details are open. While the details of an entity are
/// open, a click on another row shows its details instead, and a click on the same row closes
/// them. The context menu and the menu at the end of each row have View Details, the actions of
/// the entity, and Add to Hotbar or Remove from Hotbar.
struct CatalogTable: View {
  let feature: CatalogFeature
  let category: CatalogCategory?
  let tableId: String

  @State private var search = ""
  @State private var sort = ListSortParams()
  @State private var hoveredRow: String?
  @AppStorage private var customization: TableColumnCustomization<CatalogEntitySummary>

  init(feature: CatalogFeature, category: CatalogCategory?, tableId: String) {
    self.feature = feature
    self.category = category
    self.tableId = tableId
    _customization = AppStorage(wrappedValue: TableColumnCustomization(), "listColumns.\(tableId)")
  }

  private var columns: [CatalogColumn] {
    CatalogColumns.columns(for: category, registry: feature.registry)
  }

  private var visibleColumns: [CatalogColumn] {
    let hidden = feature.preferences.hiddenColumns
    return columns.filter { !hidden.isHidden(tableId: tableId, columns: [$0.id]) }
  }

  private func shownItems(_ items: [CatalogEntitySummary]) -> [CatalogEntitySummary] {
    let filters: [SearchFilter<CatalogEntitySummary>] = columns.compactMap { column in
      column.searchFilter.map { filter in { filter($0) } }
    }
    let found = ListFiltering.search(items, for: search, using: filters)
    guard let sortBy = sort.sortBy, let key = columns.first(where: { $0.id == sortBy })?.sortKey else {
      return found
    }
    return ListSorting.sorted(found, by: key, direction: sort.orderBy ?? .asc)
  }

  var body: some View {
    let items = feature.entities(in: category)
    let shown = shownItems(items)
    let isFiltered = !search.isEmpty
    table(shown)
      .overlay { emptyState(isEmpty: shown.isEmpty, isFiltered: isFiltered) }
      .navigationTitle(category?.name ?? "Browse All")
      .navigationSubtitle(ListSummary.text(total: items.count, shown: shown.count, isFiltered: isFiltered))
      .searchable(text: $search, placement: .toolbar, prompt: Text(defaultSearchPrompt))
      .toolbar { toolbarContent }
      .detailPanel(isPresented: detailsShown) {
        if let id = feature.detailsEntityId, let entity = feature.shell.entities[id] {
          CatalogEntityDetailsView(feature: feature, entity: entity) { label in
            search = label
            feature.detailsEntityId = nil
          }
        }
      }
  }

  private var detailsShown: Binding<Bool> {
    Binding {
      feature.detailsEntityId.map { feature.shell.entities[$0] != nil } ?? false
    } set: { shown in
      if !shown { feature.detailsEntityId = nil }
    }
  }

  // MARK: Table

  private func table(_ shown: [CatalogEntitySummary]) -> some View {
    Table(of: CatalogEntitySummary.self, selection: selection, sortOrder: sortOrder, columnCustomization: $customization)
    {
      TableColumnForEach(visibleColumns) { column in
        TableColumn(column.title, sortUsing: ColumnComparator(columnId: column.id, key: column.sortKey ?? { _ in .none }))
        { entity in
          cell(column, entity)
            .frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
            .contentShape(Rectangle())
            .onTapGesture { if entity.isEnabled { feature.rowClicked(entity) } }
            .opacity(entity.isEnabled ? 1 : 0.5)
            .onHover { inside in
              if inside {
                hoveredRow = entity.uid
              } else if hoveredRow == entity.uid {
                hoveredRow = nil
              }
            }
        }
        .width(min: column.id == CatalogColumns.nameId ? 160 : 60, ideal: column.id == CatalogColumns.nameId ? 260 : 120)
        .customizationID(column.id)
        .disabledCustomizationBehavior([.visibility, .reorder])
      }
      TableColumn("", sortUsing: ColumnComparator<CatalogEntitySummary>(columnId: "menu", key: { _ in .none })) {
        entity in
        // A disabled row takes no click, as `pointer-events: none` does in Electron, so its menu
        // does not open.
        ObjectMenu(items: rowMenu(entity))
          .accessibilityLabel("Actions for \(entity.name)")
          .disabled(!entity.isEnabled)
          .opacity(entity.isEnabled ? 1 : 0.5)
      }
      .width(28)
      .customizationID("menu")
      .disabledCustomizationBehavior([.visibility, .reorder, .resize])
    } rows: {
      ForEach(shown) { entity in
        TableRow(entity)
      }
    }
    .contextMenu(forSelectionType: String.self) { ids in
      if let id = ids.first, let entity = feature.shell.entities[id], entity.isEnabled {
        ObjectMenuButtons(items: rowMenu(entity))
      }
    } primaryAction: { ids in
      if let id = ids.first, let entity = feature.shell.entities[id], entity.isEnabled {
        feature.run(entity)
      }
    }
  }

  /// The row of the open details is the selected one. A move with the keyboard while details are
  /// open shows the details of the new row; a click goes through `rowClicked` instead.
  private var selection: Binding<Set<String>> {
    Binding {
      feature.detailsEntityId.map { [$0] } ?? []
    } set: { ids in
      guard NSEvent.pressedMouseButtons & 1 == 0, feature.detailsEntityId != nil, ids.count == 1,
        let id = ids.first, feature.shell.entities[id]?.isEnabled == true
      else { return }
      feature.detailsEntityId = id
    }
  }

  private var sortOrder: Binding<[ColumnComparator<CatalogEntitySummary>]> {
    Binding {
      guard let sortBy = sort.sortBy, let key = columns.first(where: { $0.id == sortBy })?.sortKey else { return [] }
      return [ColumnComparator(columnId: sortBy, order: sort.orderBy == .desc ? .reverse : .forward, key: key)]
    } set: { comparators in
      guard let first = comparators.first, columns.first(where: { $0.id == first.columnId })?.sortKey != nil else {
        return
      }
      sort = ListSortParams(sortBy: first.columnId, orderBy: first.order == .reverse ? .desc : .asc)
    }
  }

  @ViewBuilder
  private func cell(_ column: CatalogColumn, _ entity: CatalogEntitySummary) -> some View {
    switch column.id {
    case CatalogColumns.nameId:
      CatalogNameCell(
        feature: feature, entity: entity, showsPin: hoveredRow == entity.uid)
    case CatalogColumns.labelsId:
      ScrollView(.horizontal) {
        HStack(spacing: 6) {
          ForEach(entity.labelTexts, id: \.self) { label in
            Button {
              search = label
            } label: {
              Badge(label, size: .small, isExpandable: false)
            }
            .buttonStyle(.plain)
            .help(label)
          }
        }
      }
      .scrollIndicators(.never)
    case CatalogColumns.statusId:
      Text(entity.phase ?? "")
        .foregroundStyle(
          CatalogColumns.tone(forPhase: entity.phase).map { AnyShapeStyle($0.text) }
            ?? (CatalogColumns.isFaint(phase: entity.phase) ? AnyShapeStyle(.secondary) : AnyShapeStyle(.primary)))
    default:
      Text(column.value(entity))
        .lineLimit(1)
        .truncationMode(.tail)
    }
  }

  /// View Details, the context menu items of the entity, then the hotbar toggle.
  private func rowMenu(_ entity: CatalogEntitySummary) -> [ObjectMenuItem] {
    let details = ObjectMenuItem(id: "open-details", title: "View Details", systemImage: "info.circle") {
      [feature] in feature.detailsEntityId = entity.uid
    }
    let items = feature.normalizedMenuItems(for: entity).enumerated().map { index, item in
      ObjectMenuItem(
        id: "menu-\(index)-\(item.title)", title: item.title, systemImage: MaterialSymbol.symbol(for: item.icon),
        role: item.icon == "delete" ? .destructive : nil, action: item.action)
    }
    return [details] + items + [feature.shell.hotbarToggleItem(for: entity)]
  }

  // MARK: Toolbar and states

  @ToolbarContentBuilder private var toolbarContent: some ToolbarContent {
    ToolbarItem {
      Menu {
        ForEach(columns) { column in
          Toggle(
            column.title,
            isOn: Binding {
              !feature.preferences.hiddenColumns.isHidden(tableId: tableId, columns: [column.id])
            } set: { _ in
              var hidden = feature.preferences.hiddenColumns
              hidden.toggle(tableId: tableId, column: column.id)
              feature.preferences.setHiddenColumns(hidden)
            })
        }
      } label: {
        Label("Columns", systemImage: "tablecells")
      }
      .help("Columns")
    }
    if let category {
      let items = feature.registry.addMenuItems(for: category)
      if !items.isEmpty {
        ToolbarItem {
          CatalogAddButton(items: items)
        }
      }
    }
  }

  @ViewBuilder private func emptyState(isEmpty: Bool, isFiltered: Bool) -> some View {
    if isEmpty {
      if isFiltered {
        ContentUnavailableView {
          Label("No items found.", systemImage: "magnifyingglass")
        } actions: {
          Button("Reset Filters") { search = "" }
        }
      } else {
        ContentUnavailableView("Item list is empty", systemImage: "tray")
      }
    }
  }
}

/// The avatar and the name of an entity, and the pin that adds it to the hotbar or removes it,
/// which shows while the pointer is over the row.
struct CatalogNameCell: View {
  let feature: CatalogFeature
  let entity: CatalogEntitySummary
  let showsPin: Bool

  var body: some View {
    let isPinned = feature.shell.isInActiveHotbar(entity.uid)
    let pinTitle = isPinned ? "Remove from Hotbar" : "Add to Hotbar"
    HStack(spacing: 8) {
      EntityAvatar(
        title: entity.name, shortName: entity.displayShortName, colorSeed: "\(entity.name)-\(entity.sourceText)",
        size: 24, imageSrc: entity.iconSrc, material: entity.iconMaterial, background: entity.iconBackground)
      Text(entity.name)
        .lineLimit(1)
        .truncationMode(.tail)
      Spacer(minLength: 4)
      if feature.shell.activeHotbar != nil {
        Button {
          if isPinned {
            feature.shell.removeFromActiveHotbar(entity.uid)
          } else {
            feature.shell.addToActiveHotbar(entity)
          }
        } label: {
          Label(pinTitle, systemImage: isPinned ? "pin.slash" : "pin")
            .labelStyle(.iconOnly)
        }
        .buttonStyle(.borderless)
        .help(pinTitle)
        .opacity(showsPin ? 1 : 0)
        .accessibilityHidden(true)
      }
    }
    .accessibilityElement(children: .combine)
    .accessibilityAction(named: pinTitle) {
      if isPinned {
        feature.shell.removeFromActiveHotbar(entity.uid)
      } else {
        feature.shell.addToActiveHotbar(entity)
      }
    }
  }
}

/// The add button of a category, as `CatalogAddButton`: one item runs at a click; with more, a
/// click runs the default item and the menu offers all of them.
struct CatalogAddButton: View {
  let items: [CatalogAddMenuItem]

  var body: some View {
    let defaultItem = items.first(where: \.isDefault) ?? (items.count == 1 ? items.first : nil)
    if items.count == 1, let item = items.first {
      Button(action: item.action) {
        Label(item.title, systemImage: "plus")
      }
      .help(item.title)
    } else if let defaultItem {
      Menu {
        menuButtons
      } label: {
        Label("Add", systemImage: "plus")
      } primaryAction: {
        defaultItem.action()
      }
      .help(defaultItem.title)
    } else {
      Menu {
        menuButtons
      } label: {
        Label("Add", systemImage: "plus")
      }
      .help("Add")
    }
  }

  private var menuButtons: some View {
    ForEach(items) { item in
      Button(action: item.action) {
        Label(item.title, systemImage: MaterialSymbol.symbol(for: item.icon))
      }
    }
  }
}
