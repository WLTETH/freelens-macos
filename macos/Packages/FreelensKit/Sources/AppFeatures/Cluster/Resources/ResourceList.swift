/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import DesignSystem
import Foundation
import KubeKit
import Observation
import SwiftUI

/// A list of the objects of one kind: what `KubeObjectListLayout` takes in the Electron app.
/// Register it with `ClusterResourceRegistration.list(path, list)`.
@MainActor
public struct ResourceList<T: KubeModel> {
  public var kind: ResourceKind<T>
  /// The title of the page, such as "Events".
  public var title: String
  /// Names the list in the stored sort and hidden columns, as the `tableId` of the Electron list.
  public var tableId: String
  /// The name in the placeholder of the search field, "Search Events...". The title by default.
  public var resourceName: String?
  /// The whole placeholder of the search field, for the lists whose header customizes it, such as
  /// "Search...". It wins over `resourceName`.
  public var searchPlaceholder: String?
  /// The button that adds an object, with the dialog it opens (`addRemoveButtons.onAdd`).
  public var add: ResourceAdd?
  /// The columns, in order. The list adds a last column with the menu of each row.
  public var columns: (ResourceContext) -> [ResourceColumn<T>]
  /// The texts of an object that the search looks at. Without any, the list has no search field.
  public var searchFilters: [SearchFilter<T>]
  /// The sort until the user picks one (`sortByDefault`).
  public var defaultSort: ListSortParams
  /// Offers the Columns menu, which hides and shows columns (`isConfigurable`).
  public var isConfigurable: Bool
  /// The columns hidden until the user chooses otherwise.
  public var defaultHiddenColumns: Set<String>
  /// Lets the user select rows and remove them together (`isSelectable`).
  public var isSelectable: Bool
  /// Notices after the load errors in the line above the rows, such as a limit of the store.
  public var info: ((ResourceContext) -> AnyView)?
  /// The text in the table when the list could not load (`failedToLoadMessage`).
  public var failedToLoadMessage: String?
  /// Leaves out the objects a control of the page filters away, such as the groups of the custom
  /// resource definitions. It runs while the page renders, so what it reads from an observable
  /// type updates the list.
  public var rowFilter: ((ResourceContext) -> (T) -> Bool)?
  /// Controls at the start of the toolbar, next to the namespace selector.
  public var toolbar: ((ResourceContext) -> AnyView)?

  public init(
    kind: ResourceKind<T>, title: String, tableId: String, resourceName: String? = nil,
    searchPlaceholder: String? = nil, add: ResourceAdd? = nil,
    searchFilters: [SearchFilter<T>] = [{ $0.searchFields }], defaultSort: ListSortParams = ListSortParams(),
    isConfigurable: Bool = false, defaultHiddenColumns: Set<String> = [], isSelectable: Bool = true,
    info: ((ResourceContext) -> AnyView)? = nil, columns: @escaping (ResourceContext) -> [ResourceColumn<T>]
  ) {
    self.kind = kind
    self.title = title
    self.tableId = tableId
    self.resourceName = resourceName
    self.searchPlaceholder = searchPlaceholder
    self.add = add
    self.columns = columns
    self.searchFilters = searchFilters
    self.defaultSort = defaultSort
    self.isConfigurable = isConfigurable
    self.defaultHiddenColumns = defaultHiddenColumns
    self.isSelectable = isSelectable
    self.info = info
  }

  /// The placeholder of the search field.
  public var searchPrompt: String { searchPlaceholder ?? "Search \(resourceName ?? title)..." }
}

/// The add button of a list and the dialog it opens. The dialog gets the context and a function
/// that closes it.
@MainActor
public struct ResourceAdd {
  /// The tooltip of the button, such as "Create new Secret".
  public var help: String
  public var dialog: (_ context: ResourceContext, _ close: @escaping @MainActor () -> Void) -> AnyView

  public init(
    help: String, dialog: @escaping (_ context: ResourceContext, _ close: @escaping @MainActor () -> Void) -> AnyView
  ) {
    self.help = help
    self.dialog = dialog
  }
}

/// The page of a `ResourceList`: the table with its search, sort, columns and menus, the namespace
/// filter for a namespaced kind, and the load state. The details of a row open in the panel of the
/// cluster.
struct ResourceListPage<T: KubeModel>: View {
  let list: ResourceList<T>
  let context: ResourceContext

  @State private var model = ResourceListModel<T>()
  @State private var selection: Set<String> = []
  @State private var isAdding = false

  private var session: ClusterSession { context.session }
  private var resources: ClusterResources { context.resources }

  private var rows: [ResourceRow<T>] {
    guard let rowFilter = list.rowFilter?(context) else { return model.rows }
    return model.rows.filter { rowFilter($0.object) }
  }

  private var state: ListLoadState {
    if case .failed = model.state, let message = list.failedToLoadMessage { return .failed(message: message) }
    return model.state
  }

  var body: some View {
    let columns = list.columns(context)
    ListLayout(
      title: list.title, tableId: list.tableId, items: rows, state: state,
      columns: columns.map { $0.listColumn() } + [menuColumn],
      searchFilters: list.searchFilters.map { filter in { filter($0.object) } },
      searchPrompt: list.searchPrompt, info: info, search: search, sort: sort, hiddenColumns: hiddenColumns,
      isConfigurable: list.isConfigurable, defaultHiddenColumns: list.defaultHiddenColumns,
      selection: $selection, detailItem: detailItem, rowName: { $0.object.name }, actions: actions,
      confirm: context.confirm
    )
    .toolbar {
      if let toolbar = list.toolbar {
        ToolbarItem {
          toolbar(context)
        }
      }
      if list.kind.resource.isNamespaced {
        ToolbarItem {
          NamespaceSelectorView(selection: session.selection)
        }
      }
      if !list.searchFilters.isEmpty {
        ToolbarItem {
          Toggle(
            "Link Search", systemImage: "link",
            isOn: Binding { resources.isSearchLinked } set: { setSearchLinked($0) }
          )
          .toggleStyle(.button)
          .help(resources.isSearchLinked ? "Unlink search (per-view)" : "Link search (shared)")
        }
      }
    }
    .sheet(isPresented: $isAdding) {
      if let add = list.add {
        add.dialog(context) { isAdding = false }
      }
    }
    .task(id: context.clusterId) {
      await model.run(
        store: list.kind.store(in: session), session: session, staticItems: list.kind.staticItems?(session))
    }
  }

  // MARK: Columns and actions

  private var menuColumn: ListColumn<ResourceRow<T>> {
    let kind = list.kind
    let context = context
    // `showWithColumn` keeps the column out of the Columns menu: nothing hides it.
    return ListColumn(id: "menu", title: "", showWithColumn: "menu", minWidth: 28, idealWidth: 28, maxWidth: 28) {
      row in
      ObjectMenu(items: kind.menu(for: row.object, context: context))
        .accessibilityLabel("Actions for \(row.object.name)")
    }
  }

  private var actions: ListActions<ResourceRow<T>> {
    let kind = list.kind
    let context = context
    return ListActions(
      rowMenu: { row in kind.menu(for: row.object, context: context) },
      remove: list.isSelectable && kind.isRemovable ? Self.remove(kind: kind, session: context.session) : nil,
      add: list.add.map { _ in { isAdding = true } }, addHelp: list.add?.help ?? "Add")
  }

  /// Deletes the rows together, as `removeItems` of the store.
  private static func remove(kind: ResourceKind<T>, session: ClusterSession) -> @MainActor ([ResourceRow<T>]) async throws
    -> Void
  {
    let resource = kind.resource
    let didDelete = kind.didDelete
    let removeOne: @MainActor (T, ClusterSession) async throws -> Void =
      kind.removeRow ?? { object, session in
        try await ResourceDelete.delete(object, resource: resource, mode: .delete, client: session.client)
        didDelete?(object, session)
      }
    return { rows in
      let objects = rows.map(\.object)
      try await withThrowingTaskGroup(of: Void.self) { group in
        for object in objects {
          group.addTask { try await removeOne(object, session) }
        }
        try await group.waitForAll()
      }
    }
  }

  private var info: AnyView? {
    let errors = model.loadErrors
    let extra = list.info?(context)
    let unreachable = session.reachability.isClusterUnreachable
    guard !errors.isEmpty || extra != nil || unreachable else { return nil }
    return AnyView(
      HStack(spacing: 8) {
        extra
        if !errors.isEmpty {
          Label("Load errors", systemImage: "exclamationmark.triangle.fill")
            .labelStyle(.iconOnly)
            .foregroundStyle(StatusTone.warning.text)
            .help(errors.joined(separator: "\n"))
            .accessibilityLabel("Load errors")
            .accessibilityValue(errors.joined(separator: ", "))
        }
        if unreachable {
          Label(Self.unreachableText, systemImage: "exclamationmark.arrow.triangle.2.circlepath")
            .labelStyle(.iconOnly)
            .foregroundStyle(StatusTone.warning.text)
            .help(Self.unreachableText)
            .accessibilityIdentifier("kube-object-list-layout-cluster-unreachable")
        }
      })
  }

  /// The tooltip of the icon that `KubeObjectListLayout` shows while the cluster does not answer.
  static var unreachableText: String {
    "Freelens cannot reach the cluster. The list may be out of date until it reconnects."
  }

  // MARK: Bindings

  /// The row of the open details. A click on a row opens the details of its object; closing them
  /// from the list closes them only while they show one of its rows.
  private var detailItem: Binding<String?> {
    let session = session
    let rows = model.rows
    return Binding {
      guard let link = session.detailsLink else { return nil }
      return rows.first { Self.link(of: $0.object, kind: list.kind) == link }?.id
    } set: { id in
      if let id, let row = rows.first(where: { $0.id == id }) {
        session.detailsLink = Self.link(of: row.object, kind: list.kind)
      } else if id == nil, let link = session.detailsLink,
        rows.contains(where: { Self.link(of: $0.object, kind: list.kind) == link })
      {
        session.detailsLink = nil
      }
    }
  }

  static func link(of object: T, kind: ResourceKind<T>) -> String {
    object.selfLink ?? kind.resource.selfLink(name: object.name, namespace: object.namespace)
  }

  private var sort: Binding<ListSortParams> {
    let settings = resources.tableSettings
    let clusterId = context.clusterId
    let tableId = list.tableId
    let fallback = list.defaultSort
    return Binding {
      settings.sort(clusterId: clusterId, tableId: tableId, default: fallback)
    } set: {
      settings.setSort($0, clusterId: clusterId, tableId: tableId)
    }
  }

  private var hiddenColumns: Binding<HiddenColumns> {
    let resources = resources
    let tableId = list.tableId
    let defaults = list.defaultHiddenColumns
    let isConfigurable = list.isConfigurable
    return Binding {
      var hidden = resources.preferences.hiddenColumns
      // Until the stored preferences load, the defaults of the list apply.
      if isConfigurable { hidden.applyDefaults(tableId: tableId, hidden: defaults) }
      return hidden
    } set: {
      resources.preferences.setHiddenColumns($0)
    }
  }

  private var searchKey: String {
    ResourceSearches.key(
      clusterId: context.clusterId, namespaces: session.selection.contextNamespaces, prompt: list.searchPrompt,
      isLinked: resources.isSearchLinked)
  }

  private var search: Binding<String> {
    let searches = resources.searches
    let key = searchKey
    return Binding { searches.value(for: key) } set: { searches.set($0, for: key) }
  }

  /// Links or unlinks the search, and keeps the text that shows (`togglePersistence`).
  private func setSearchLinked(_ linked: Bool) {
    let current = resources.searches.value(for: searchKey)
    resources.setSearchLinked(linked)
    if !current.isEmpty {
      resources.searches.set(current, for: searchKey)
    }
  }
}

/// The objects a list shows, from the store of the kind, kept current while the page shows.
@MainActor
@Observable
final class ResourceListModel<T: KubeModel> {
  private(set) var rows: [ResourceRow<T>] = []
  private(set) var isLoaded = false
  private(set) var failedLoading = false
  @ObservationIgnored private var watch: ResourceWatch?
  /// Grows when the watch changes, so that `loadErrors` is read again.
  private var watchGeneration = 0

  var loadErrors: [String] {
    _ = watchGeneration
    return watch?.loadErrors ?? []
  }

  /// What the table shows while it has no rows: a failure first, then a spinner until the store
  /// loads (`renderNoItems`).
  var state: ListLoadState {
    if failedLoading { return .failed() }
    return isLoaded ? .loaded : .loading
  }

  /// Watches the store and shows the objects of the selected namespaces, until the task ends.
  func run(store: KubeObjectStore<T>, session: ClusterSession, staticItems: [T]? = nil) async {
    if let staticItems {
      apply(items: staticItems, isLoaded: true, failedLoading: false, filter: NamespaceFilter())
      while !Task.isCancelled { try? await Task.sleep(for: .seconds(3600)) }
      return
    }
    let watch = session.stores.watch(store)
    self.watch = watch
    watchGeneration += 1
    defer {
      watch.cancel()
      self.watch = nil
      watchGeneration += 1
    }
    for await snapshot in await store.updates() {
      apply(
        items: snapshot.items, isLoaded: snapshot.isLoaded, failedLoading: snapshot.failedLoading,
        filter: session.selection.filter)
    }
  }

  func apply(items: [T], isLoaded: Bool, failedLoading: Bool, filter: NamespaceFilter) {
    rows = filter.filter(items).map { ResourceRow(object: $0) }
    self.isLoaded = isLoaded
    self.failedLoading = failedLoading
  }
}
