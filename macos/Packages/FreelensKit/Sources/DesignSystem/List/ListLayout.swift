/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import AppKit
import SwiftUI

/// What a list can do besides showing rows. Each action that is `nil` has no control.
public struct ListActions<Item> {
  /// The actions of one row, shown in its context menu.
  public var rowMenu: ((Item) -> [ObjectMenuItem])?
  /// Removes the selected rows after the user confirms.
  public var remove: (@MainActor ([Item]) async throws -> Void)?
  /// Changes the question asked before `remove`. Gets the selected rows.
  public var customizeRemove: (([Item]) -> RemoveQuestion)?
  public var add: (() -> Void)?
  public var addHelp: String

  public init(
    rowMenu: ((Item) -> [ObjectMenuItem])? = nil, remove: (@MainActor ([Item]) async throws -> Void)? = nil,
    customizeRemove: (([Item]) -> RemoveQuestion)? = nil, add: (() -> Void)? = nil, addHelp: String = "Add"
  ) {
    self.rowMenu = rowMenu
    self.remove = remove
    self.customizeRemove = customizeRemove
    self.add = add
    self.addHelp = addHelp
  }
}

/// Replaces parts of the question a list asks before it removes rows.
public struct RemoveQuestion {
  public var message: AttributedString?
  public var labelOk: String?

  public init(message: AttributedString? = nil, labelOk: String? = nil) {
    self.message = message
    self.labelOk = labelOk
  }
}

/// A list of objects: a sortable table with a search field, a count, a Columns menu and
/// remove and add buttons.
///
/// - The title and the count ("12 items", or "Filtered: 3 / 12" while a search is on) go to the
///   window title. The search field and the buttons go to the toolbar, which floats on glass; the
///   rows stay on the plain content background.
/// - A click on a row selects it and opens its details, and a click on the row whose details are
///   open closes them (see `DetailToggle`). Closing the details clears a single selection.
///   Command-click and Shift-click select more rows for removal, and Delete asks to remove them.
/// - The sort, the hidden columns and the search come from bindings, so the caller stores them.
///   Column widths stay with the table, per `tableId`. Columns keep their order.
public struct ListLayout<Item: Identifiable>: View where Item.ID: Hashable {
  let title: String
  let tableId: String
  let items: [Item]
  let state: ListLoadState
  let columns: [ListColumn<Item>]
  let searchFilters: [SearchFilter<Item>]
  let searchPrompt: String
  let info: AnyView?
  let isConfigurable: Bool
  let defaultHiddenColumns: Set<String>
  let rowName: (Item) -> String
  let actions: ListActions<Item>
  let confirm: ConfirmPresenter

  @Binding var search: String
  @Binding var sort: ListSortParams
  @Binding var hiddenColumns: HiddenColumns
  @Binding var selection: Set<Item.ID>
  @Binding var detailItem: Item.ID?

  @AppStorage private var customization: TableColumnCustomization<Item>
  @State private var detailToggle = DetailToggle<Item.ID>()

  /// - Parameters:
  ///   - items: Every item of the list; the layout searches and sorts them.
  ///   - searchFilters: The texts of an item that the search looks at. Without filters, the list
  ///     has no search field.
  ///   - searchPrompt: The placeholder of the search field, such as "Search Pods...".
  ///   - info: Notices next to the count, such as load errors or the limit of shown events. They
  ///     show in a line above the rows.
  ///   - isConfigurable: Offers the Columns menu, which hides and shows columns.
  ///   - defaultHiddenColumns: The columns hidden until the user chooses otherwise.
  ///   - rowName: The name of an item in the remove question.
  public init(
    title: String, tableId: String, items: [Item], state: ListLoadState, columns: [ListColumn<Item>],
    searchFilters: [SearchFilter<Item>] = [], searchPrompt: String = defaultSearchPrompt, info: AnyView? = nil,
    search: Binding<String>, sort: Binding<ListSortParams>,
    hiddenColumns: Binding<HiddenColumns>, isConfigurable: Bool = false, defaultHiddenColumns: Set<String> = [],
    selection: Binding<Set<Item.ID>>, detailItem: Binding<Item.ID?>, rowName: @escaping (Item) -> String,
    actions: ListActions<Item> = ListActions(), confirm: ConfirmPresenter
  ) {
    self.title = title
    self.tableId = tableId
    self.items = items
    self.state = state
    self.columns = columns
    self.searchFilters = searchFilters
    self.searchPrompt = searchPrompt
    self.info = info
    self.isConfigurable = isConfigurable
    self.defaultHiddenColumns = defaultHiddenColumns
    self.rowName = rowName
    self.actions = actions
    self.confirm = confirm
    _search = search
    _sort = sort
    _hiddenColumns = hiddenColumns
    _selection = selection
    _detailItem = detailItem
    _customization = AppStorage(wrappedValue: TableColumnCustomization<Item>(), "listColumns.\(tableId)")
  }

  var isFiltered: Bool { !search.isEmpty && !searchFilters.isEmpty }

  var shownItems: [Item] {
    let found = ListFiltering.search(items, for: search, using: searchFilters)
    guard let sortBy = sort.sortBy, let key = columns.first(where: { $0.id == sortBy })?.sortKey else {
      return found
    }
    return ListSorting.sorted(found, by: key, direction: sort.orderBy ?? .asc)
  }

  var visibleColumns: [ListColumn<Item>] {
    guard isConfigurable else {
      return columns
    }
    return columns.filter { !hiddenColumns.isHidden(tableId: tableId, columns: [$0.id, $0.showWithColumn]) }
  }

  var sortOrder: Binding<[ColumnComparator<Item>]> {
    Binding {
      guard let sortBy = sort.sortBy, let key = columns.first(where: { $0.id == sortBy })?.sortKey else {
        return []
      }
      return [ColumnComparator(columnId: sortBy, order: sort.orderBy == .desc ? .reverse : .forward, key: key)]
    } set: { comparators in
      guard let first = comparators.first, columns.first(where: { $0.id == first.columnId })?.sortKey != nil
      else {
        return
      }
      sort = ListSortParams(sortBy: first.columnId, orderBy: first.order == .reverse ? .desc : .asc)
    }
  }

  public var body: some View {
    let shown = shownItems
    let selected = shown.filter { selection.contains($0.id) }
    table(shown)
      .overlay { emptyState(isEmpty: shown.isEmpty) }
      .navigationTitle(title)
      .navigationSubtitle(ListSummary.text(total: items.count, shown: shown.count, isFiltered: isFiltered))
      .safeAreaInset(edge: .top, spacing: 0) {
        if let info {
          info
            .font(.callout)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
        }
      }
      .modifier(SearchModifier(isOn: !searchFilters.isEmpty, prompt: searchPrompt, search: $search))
      .toolbar { toolbarContent(selected: selected) }
      .onDeleteCommand(perform: actions.remove != nil && !selected.isEmpty ? { requestRemove(selected) } : nil)
      .onAppear {
        if isConfigurable {
          hiddenColumns.applyDefaults(tableId: tableId, hidden: defaultHiddenColumns)
        }
      }
      .onChange(of: selection) { _, newSelection in
        detailToggle.selectionChanged(to: newSelection, isMouseDown: NSEvent.pressedMouseButtons & 1 != 0)
        if detailItem != detailToggle.detail {
          detailItem = detailToggle.detail
        }
      }
      .onChange(of: detailItem, initial: true) { _, newDetail in
        if detailToggle.detail != newDetail {
          detailToggle.setDetail(newDetail)
        }
        if newDetail == nil {
          selection = DetailToggle.selectionAfterClosing(selection)
        }
      }
  }

  private func table(_ shown: [Item]) -> some View {
    Table(of: Item.self, selection: $selection, sortOrder: sortOrder, columnCustomization: $customization) {
      TableColumnForEach(visibleColumns) { column in
        // A column that does not sort still needs a comparator, because every column of a table
        // has the same comparator type. The sort order setter ignores a click on it.
        TableColumn(
          column.title, sortUsing: ColumnComparator(columnId: column.id, key: column.comparatorKey)
        ) { item in
          column.content(item)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .simultaneousGesture(TapGesture().onEnded { rowClicked(item.id) })
        }
        .width(min: column.minWidth, ideal: column.idealWidth, max: column.maxWidth)
        .customizationID(column.id)
        // The Columns menu hides columns, and the Electron app does not reorder them.
        .disabledCustomizationBehavior([.visibility, .reorder])
      }
    } rows: {
      ForEach(shown) { item in
        TableRow(item)
      }
    }
    .contextMenu(forSelectionType: Item.ID.self) { ids in
      rowContextMenu(ids)
    } primaryAction: { ids in
      if let id = ids.first {
        detailItem = id
      }
    }
  }

  @ViewBuilder private func rowContextMenu(_ ids: Set<Item.ID>) -> some View {
    if ids.count == 1, let id = ids.first, let item = items.first(where: { $0.id == id }),
      let rowMenu = actions.rowMenu
    {
      ObjectMenuButtons(items: rowMenu(item))
    } else if ids.count > 1, actions.remove != nil {
      Button(role: .destructive) {
        requestRemove(shownItems.filter { ids.contains($0.id) })
      } label: {
        Label("Remove \(ids.count) Items", systemImage: "trash")
      }
    }
  }

  @ViewBuilder private func emptyState(isEmpty: Bool) -> some View {
    if isEmpty {
      switch state {
      case .failed(let message):
        ContentUnavailableView(message, systemImage: "exclamationmark.triangle")
      case .loading:
        ProgressView()
          .controlSize(.large)
          .accessibilityLabel("Loading")
      case .loaded where isFiltered:
        ContentUnavailableView {
          Label("No items found.", systemImage: "magnifyingglass")
        } actions: {
          Button("Reset Filters") { search = "" }
        }
      case .loaded:
        ContentUnavailableView("Item list is empty", systemImage: "tray")
      }
    }
  }

  @ToolbarContentBuilder private func toolbarContent(selected: [Item]) -> some ToolbarContent {
    if isConfigurable {
      ToolbarItem {
        Menu {
          ForEach(columns.filter { $0.showWithColumn == nil }) { column in
            Toggle(
              column.title,
              isOn: Binding {
                !hiddenColumns.isHidden(tableId: tableId, columns: [column.id])
              } set: { _ in
                hiddenColumns.toggle(tableId: tableId, column: column.id)
              })
          }
        } label: {
          Label("Columns", systemImage: "tablecells")
        }
        .help("Columns")
      }
    }
    if actions.remove != nil {
      ToolbarItem {
        Button {
          requestRemove(selected)
        } label: {
          Label("Remove", systemImage: "minus")
        }
        .help(selected.isEmpty ? "Remove" : "Remove selected items (\(selected.count))")
        .disabled(selected.isEmpty)
      }
    }
    if let add = actions.add {
      ToolbarItem {
        Button(action: add) {
          Label(actions.addHelp, systemImage: "plus")
        }
        .help(actions.addHelp)
      }
    }
  }

  private func rowClicked(_ id: Item.ID) {
    detailToggle.rowClicked(
      id, extendsSelection: !NSEvent.modifierFlags.intersection([.command, .shift]).isEmpty)
    detailItem = detailToggle.detail
  }

  private func requestRemove(_ chosen: [Item]) {
    guard let remove = actions.remove else {
      return
    }
    guard !chosen.isEmpty else {
      return
    }
    let custom = actions.customizeRemove?(chosen)
    confirm.open(
      ConfirmRequest(
        message: custom?.message ?? RemoveMessage.make(names: chosen.map(rowName)),
        labelOk: custom?.labelOk ?? "Remove", okRole: .destructive,
        ok: { try await remove(chosen) }))
  }
}

/// The placeholder of the search field when the list names none, as in the Electron app.
public let defaultSearchPrompt = "Search..."

struct SearchModifier: ViewModifier {
  let isOn: Bool
  let prompt: String
  @Binding var search: String

  func body(content: Content) -> some View {
    if isOn {
      content.searchable(text: $search, placement: .toolbar, prompt: Text(prompt))
    } else {
      content
    }
  }
}
