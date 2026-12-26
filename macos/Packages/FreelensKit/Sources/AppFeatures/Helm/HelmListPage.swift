/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import DesignSystem
import Foundation
import SidecarClient
import SwiftUI

/// What the Helm pages need of the page they sit in: the context of the cluster, and `HelmAPI`.
/// The pages show a notice until the sidecar is connected, as nothing else can answer for Helm.
struct HelmPageHost<Content: View>: View {
  let context: ResourceContext
  let content: (any HelmAPI) -> Content

  init(context: ResourceContext, @ViewBuilder content: @escaping (any HelmAPI) -> Content) {
    self.context = context
    self.content = content
  }

  var body: some View {
    if let messaging = context.resources.messaging {
      content(HelmSidecarAPI(messaging: messaging))
    } else {
      ProgressView("Connecting to Helm...")
        .controlSize(.small)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
  }
}

/// A list page of Helm: the table of `ListLayout` with its search, sort and Columns menu, stored as
/// the lists of the resource kit store them. The pages of the charts and of the releases both use it,
/// as `ItemListLayout` is the list of both in the Electron app.
struct HelmListPage<Item: Identifiable & Sendable>: View where Item.ID == String {
  let context: ResourceContext
  let title: String
  let tableId: String
  let searchPrompt: String
  let items: [Item]
  let state: ListLoadState
  let columns: [ListColumn<Item>]
  let searchFilters: [SearchFilter<Item>]
  var defaultSort = ListSortParams()
  var showsNamespaceSelector = false
  var info: AnyView?
  var actions = ListActions<Item>()
  let rowName: (Item) -> String
  /// The id of the row whose details show.
  let detailID: String?
  /// Opens the details of a row, or closes them for `nil`.
  let setDetail: (String?) -> Void

  @State private var selection: Set<String> = []

  private var resources: ClusterResources { context.resources }
  private var session: ClusterSession { context.session }

  var body: some View {
    ListLayout(
      title: title, tableId: tableId, items: items, state: state,
      columns: columns + [menuColumn],
      searchFilters: searchFilters, searchPrompt: searchPrompt, info: info, search: search, sort: sort,
      hiddenColumns: hiddenColumns, isConfigurable: true, selection: $selection,
      detailItem: Binding { detailID } set: { setDetail($0) }, rowName: rowName, actions: actions,
      confirm: context.confirm
    )
    .toolbar {
      if showsNamespaceSelector {
        ToolbarItem {
          NamespaceSelectorView(selection: session.selection)
        }
      }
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

  private var menuColumn: ListColumn<Item> {
    let rowMenu = actions.rowMenu
    return ListColumn(id: "menu", title: "", showWithColumn: "menu", minWidth: 28, idealWidth: 28, maxWidth: 28) {
      item in
      if let rowMenu {
        ObjectMenu(items: rowMenu(item))
          .accessibilityLabel("Actions for \(rowName(item))")
      }
    }
  }

  private var sort: Binding<ListSortParams> {
    let settings = resources.tableSettings
    let clusterId = context.clusterId
    let tableId = tableId
    let fallback = defaultSort
    return Binding {
      settings.sort(clusterId: clusterId, tableId: tableId, default: fallback)
    } set: {
      settings.setSort($0, clusterId: clusterId, tableId: tableId)
    }
  }

  private var hiddenColumns: Binding<HiddenColumns> {
    let resources = resources
    let tableId = tableId
    return Binding {
      var hidden = resources.preferences.hiddenColumns
      hidden.applyDefaults(tableId: tableId, hidden: [])
      return hidden
    } set: {
      resources.preferences.setHiddenColumns($0)
    }
  }

  private var searchKey: String {
    ResourceSearches.key(
      clusterId: context.clusterId, namespaces: session.selection.contextNamespaces, prompt: searchPrompt,
      isLinked: resources.isSearchLinked)
  }

  private var search: Binding<String> {
    let searches = resources.searches
    let key = searchKey
    return Binding { searches.value(for: key) } set: { searches.set($0, for: key) }
  }

  private func setSearchLinked(_ linked: Bool) {
    let current = resources.searches.value(for: searchKey)
    resources.setSearchLinked(linked)
    if !current.isEmpty {
      resources.searches.set(current, for: searchKey)
    }
  }
}

/// The paths of the Helm pages: `/helm/charts/:repo?/:chartName?` and
/// `/helm/releases/:namespace?/:name?`.
enum HelmRoutes {
  static let charts = "/helm/charts"
  static let releases = "/helm/releases"

  /// The parts of a page path after `base`, decoded: `/helm/charts/bitnami/nginx` gives
  /// `["bitnami", "nginx"]`.
  static func parameters(of page: String, after base: String) -> [String] {
    segments(page).dropFirst(segments(base).count).map { $0.removingPercentEncoding ?? $0 }
  }

  /// The segments of a path, without its query and fragment.
  private static func segments(_ path: String) -> [String] {
    let end = path.firstIndex { $0 == "?" || $0 == "#" } ?? path.endIndex
    return path[..<end].split(separator: "/").map(String.init)
  }

  static func chart(repo: String, name: String) -> String {
    "\(charts)/\(segment(repo))/\(segment(name))"
  }

  static func release(namespace: String, name: String) -> String {
    "\(releases)/\(segment(namespace))/\(segment(name))"
  }

  private static func segment(_ value: String) -> String {
    value.addingPercentEncoding(withAllowedCharacters: segmentAllowed) ?? value
  }

  private static let segmentAllowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))
}
