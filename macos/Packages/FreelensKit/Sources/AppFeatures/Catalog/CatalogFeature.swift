/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import AppKit
import DesignSystem
import Foundation
import Observation
import SidecarClient
import SwiftUI
import os

/// The catalog: its page, its categories and their menus, the details of an entity, and the
/// dialogs its menus open from any page, such as the one that removes a cluster.
@MainActor
@Observable
public final class CatalogFeature {
  public let shell: ShellModel
  public let registry = CatalogRegistry()
  /// `lens-user-store`, for the hidden columns and the synced kubeconfigs.
  public let userStore = SyncedCoreStore(configName: UserPreferencesAccess.configName)
  /// `lens-weblink-store`, for adding and removing web links.
  public let weblinkStoreState = SyncedCoreStore(configName: WeblinkStore.configName)
  /// Asks before the context menu actions that need a confirmation.
  public let confirm: ConfirmPresenter

  /// The entity whose details the catalog shows, the `catalog-entity-details` parameter of the
  /// Electron catalog.
  public var detailsEntityId: String?
  /// The dialog that removes a cluster, while it is open.
  var deleteCluster: DeleteClusterDialogState?
  /// Whether the dialog that adds a web link is open.
  var isAddingWeblink = false
  /// The tab the catalog shows: `browse` or the id of a category. `nil` until the route has one.
  private(set) var activeTab: String?

  @ObservationIgnored private let defaults: UserDefaults
  @ObservationIgnored private var tabTask: Task<Void, Never>?
  @ObservationIgnored var openPanel: @MainActor (_ completion: @escaping ([String]) -> Void) -> Void
  static let logger = Logger(subsystem: "app.freelens", category: "Catalog")
  static let previousTabKey = "catalog-previous-active-tab"
  /// The id of Browse All.
  public static let browseTab = "browse"

  public var preferences: UserPreferencesAccess { UserPreferencesAccess(store: userStore) }
  public var weblinks: WeblinkStore { WeblinkStore(store: weblinkStoreState) }

  /// Registers the catalog with the shell: its page, the categories, the menus of entities and
  /// the dialogs they open.
  public init(shell: ShellModel, defaults: UserDefaults = .standard) {
    self.shell = shell
    self.defaults = defaults
    confirm = ConfirmPresenter(notifications: shell.notifications)
    openPanel = Self.openSyncPanel
    registry.onCategoriesChange = { [weak shell] categories in
      var icons = CatalogCategories()
      for category in categories {
        icons.add(category.key, icon: category.resolvedIcon)
      }
      shell?.categories = icons
    }
    CatalogBuiltIns.register(in: self)
    shell.entityMenuItems = { [weak self] entity in self?.menuItems(for: entity) ?? [] }
    shell.pageProviders.append(CatalogPageProvider(feature: self))
    shell.rootComponents.append { [weak self] in
      guard let self else { return AnyView(EmptyView()) }
      return AnyView(CatalogRootComponents(feature: self))
    }
    shell.onConnect.append { [weak self] messaging in
      guard let self else { return }
      async let user: Void = self.userStore.connect(to: messaging)
      async let weblinks: Void = self.weblinkStoreState.connect(to: messaging)
      _ = await (user, weblinks)
    }
  }

  // MARK: Entities

  /// The entities the catalog shows for `category`, or all of them for Browse All.
  public func entities(in category: CatalogCategory?) -> [CatalogEntitySummary] {
    let all = registry.filteredEntities(shell.entities.values)
    let shown = category.map { category in all.filter(category.reads) } ?? all
    return shown.sorted { $0.uid < $1.uid }
  }

  /// Opens an entity, as `catalogEntityRegistry.onRun` does.
  public func run(_ entity: CatalogEntitySummary) {
    shell.run(entity)
  }

  /// A click on a row, as `onCatalogEntityListClick`: it closes the details of that entity when
  /// they are open, opens the entity when no details are open, and else shows its details.
  public func rowClicked(_ entity: CatalogEntitySummary) {
    if detailsEntityId == entity.uid {
      detailsEntityId = nil
    } else if detailsEntityId == nil {
      run(entity)
    } else {
      detailsEntityId = entity.uid
    }
  }

  // MARK: Menus

  /// The context menu items of an entity, with the confirmation those that ask for one need.
  public func normalizedMenuItems(for entity: CatalogEntitySummary) -> [CatalogEntityMenuItem] {
    registry.contextMenuItems(for: entity).map { item in
      guard let message = item.confirmMessage else { return item }
      var normalized = item
      let action = item.action
      normalized.action = { [confirm] in
        confirm.open(ConfirmRequest(message: message, okRole: .destructive, ok: { action() }))
      }
      normalized.confirmMessage = nil
      return normalized
    }
  }

  /// The actions of an entity for the hotbar and the sidebar.
  func menuItems(for entity: CatalogEntitySummary) -> [ObjectMenuItem] {
    normalizedMenuItems(for: entity).enumerated().map { index, item in
      ObjectMenuItem(
        id: "entity-menu-\(index)-\(item.title)", title: item.title, systemImage: MaterialSymbol.symbol(for: item.icon),
        role: item.icon == "delete" ? .destructive : nil, action: item.action)
    }
  }

  // MARK: Tabs

  /// Follows the route of the catalog, as the first reaction of the Electron catalog: a route with
  /// a group and a kind opens that category, and any other opens the tab the catalog showed last.
  /// A category that no extension has added within five seconds shows an error.
  func follow(route: ShellRoute) {
    guard case .catalog(let group, let kind) = route else { return }
    let tab: String
    if let group, let kind {
      tab = "\(group)/\(kind)"
    } else {
      tab = defaults.string(forKey: Self.previousTabKey) ?? Self.browseTab
    }
    defaults.set(tab, forKey: Self.previousTabKey)
    detailsEntityId = nil
    tabTask?.cancel()
    if tab == Self.browseTab || registry.filteredCategories.contains(where: { $0.id == tab }) {
      activeTab = tab
      return
    }
    tabTask = Task { [weak self] in
      let deadline = ContinuousClock.now + .seconds(5)
      while ContinuousClock.now < deadline {
        try? await Task.sleep(for: .milliseconds(100))
        guard let self, !Task.isCancelled else { return }
        if self.registry.filteredCategories.contains(where: { $0.id == tab }) {
          self.activeTab = tab
          return
        }
      }
      guard let self, !Task.isCancelled else { return }
      Self.logger.warning("Failed to find route tab \(tab, privacy: .public)")
      self.shell.notifications.showError("Unknown category: \(tab)")
    }
  }

  /// The category of the active tab, or `nil` for Browse All. When the filters hide that
  /// category, the first one shows instead.
  var activeCategory: CatalogCategory? {
    guard let activeTab, activeTab != Self.browseTab else { return nil }
    let shown = registry.filteredCategories
    return shown.first { $0.id == activeTab } ?? shown.first
  }

  /// A click on Browse or a category in the catalog menu, as `onTabChange`.
  func selectTab(_ categoryId: String?) {
    if let categoryId, let category = registry.category(id: categoryId) {
      defaults.set(category.id, forKey: Self.previousTabKey)
      shell.navigator.navigate(to: .catalog(group: category.group, kind: category.kind))
    } else {
      defaults.removeObject(forKey: Self.previousTabKey)
      shell.navigator.navigate(to: .catalog(group: Self.browseTab))
    }
  }

  // MARK: Requests

  func request(_ channel: String, _ payload: JSONValue) async throws -> JSONValue {
    guard let messaging = shell.messaging else { throw CatalogError.notConnected }
    return try await messaging.request(channel, payload: payload)
  }

  /// Asks for kubeconfig files and folders to sync, as the path picking dialog of the Electron app.
  static func openSyncPanel(_ completion: @escaping ([String]) -> Void) {
    let panel = NSOpenPanel()
    panel.message = "Sync file(s)"
    panel.prompt = "Sync"
    panel.directoryURL = URL(filePath: NSHomeDirectory()).appending(path: ".kube", directoryHint: .isDirectory)
    panel.showsHiddenFiles = true
    panel.allowsMultipleSelection = true
    panel.canChooseFiles = true
    panel.canChooseDirectories = true
    panel.begin { response in
      guard response == .OK else { return }
      completion(panel.urls.map { $0.path(percentEncoded: false) })
    }
  }

  /// Adds kubeconfig files and folders to the synced ones, and says where the list is.
  func addSyncEntries(_ paths: [String]) {
    preferences.addSyncPaths(paths)
    shell.notifications.showSuccess(
      "Selected items has been added to Kubeconfig Sync.\n\nCheck the Preferences to see full list.",
      actions: [
        NotificationAction("Preferences") { [weak self] in
          self?.shell.navigator.navigate(to: .preferences(tab: "kubernetes"))
        }
      ])
  }
}

enum CatalogError: Error, CustomStringConvertible {
  case notConnected

  var description: String {
    switch self {
    case .notConnected: "Freelens is not connected to its background process"
    }
  }
}

/// Shows the catalog for the catalog routes, with the catalog menu as its sidebar.
@MainActor
struct CatalogPageProvider: ShellPageProvider {
  let feature: CatalogFeature

  func content(for route: ShellRoute, model: ShellModel) -> AnyView? {
    guard case .catalog = route else { return nil }
    return AnyView(CatalogView(feature: feature, route: route))
  }

  func sidebar(for route: ShellRoute, model: ShellModel) -> AnyView? {
    guard case .catalog = route else { return nil }
    return AnyView(CatalogMenuView(feature: feature))
  }
}
