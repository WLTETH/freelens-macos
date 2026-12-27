/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import DesignSystem
import Foundation
import Observation
import SidecarClient
import SwiftUI
import os

/// The state of the main window: the page, the hotbars, the catalog entities the hotbar shows,
/// and the items that features and extensions add to the sidebar, the top bar and the status bar.
@MainActor
@Observable
public final class ShellModel {
  public let navigator: Navigator
  public let notifications: NotificationStore
  /// The width and the open items of the sidebars.
  public let sidebarStorage: SidebarStorage
  /// The command palette and its shortcut.
  public let commandPalette = CommandPaletteModel()

  /// The control channel while the sidecar is connected. Features ask main through it.
  public private(set) var messaging: (any ShellMessaging)?
  /// Counts each connect and disconnect, so that a feature reloads its state with the new connection.
  public private(set) var connectionGeneration = 0
  /// The proxy of the sidecar while it runs. The app sets it.
  @ObservationIgnored public var proxy: ProxyClient?

  /// All hotbars. A change is sent to main once the hotbars are loaded.
  public private(set) var hotbarStore = HotbarStoreModel()
  /// The catalog entities by uid.
  public private(set) var entities: [String: CatalogEntitySummary] = [:]
  /// The catalog entities in the order main sends them, which is the order of the catalog list
  /// before the user sorts it.
  public private(set) var orderedEntities: [CatalogEntitySummary] = []
  /// The entity the window shows: the cluster that is open, or the built-in entity whose page is
  /// open. It stays when the page belongs to no entity.
  public private(set) var activeEntityId: String?
  /// Whether the hotbar hides until the pointer reaches the leading edge of the window.
  public var hotbarAutoHide = false
  /// The zoom of the window in percent, one of `ZoomSteps.steps`.
  public var zoom = ZoomSteps.default
  /// Whether the menu bar extra shows (`showTrayIcon`, on unless the user turned it off).
  public var showTrayIcon = true

  public var statusBarStatus: StatusBarStatus = .default
  public var statusBarItems: [StatusBarItem] = []
  /// The items of the top bar after Home, Back and Forward.
  public var topBarItems: [TopBarItem] = []
  /// The items of the sidebar of a cluster.
  public var clusterSidebarItems: [SidebarItemRegistration] = []

  /// The pins of the items of the cluster sidebar. `nil` shows no pins.
  @ObservationIgnored public var sidebarFavorites: SidebarFavorites?
  /// Saves the order of the top-level sidebar items after a drag of the item with the first key
  /// onto the item with the second key. The third value has the keys of all top-level items in
  /// their order. `nil` turns the drag off.
  @ObservationIgnored public var reorderSidebar: (@MainActor (String, String, [String]) -> Void)?
  /// The features that show pages. The first one that has a view for a route shows it.
  /// The catalog categories, for the icons of their entities.
  public var categories = CatalogCategories()
  @ObservationIgnored public var pageProviders: [any ShellPageProvider] = []
  /// The dock below the pages of a cluster.
  @ObservationIgnored public var dock: (any ShellDock)?

  /// The actions of the context menu of an entity, besides Add to Hotbar and Remove from Hotbar.
  @ObservationIgnored public var entityMenuItems: @MainActor (CatalogEntitySummary) -> [ObjectMenuItem] = { _ in [] }
  /// Runs an entity whose category an extension provides.
  @ObservationIgnored public var runDelegatedEntity: @MainActor (CatalogEntitySummary) -> Void = { _ in }
  /// Opens an address in the browser.
  @ObservationIgnored public var openURL: @MainActor (URL) -> Void = { _ in }
  /// Opens the command that switches the hotbar. `nil` while there is no command palette.
  @ObservationIgnored public var openHotbarSwitcher: (@MainActor () -> Void)?
  /// Changes the items of the sidebar of a cluster before the sidebar shows them, such as the
  /// favorites feature adds its group. `nil` shows `clusterSidebarItems` as they are.
  @ObservationIgnored public var decorateClusterSidebarItems:
    (@MainActor ([SidebarItemRegistration]) -> [SidebarItemRegistration])?
  /// Views that the window keeps whatever page it shows, such as dialogs that an entity menu
  /// opens from the hotbar, as the root frame child components of the Electron app.
  @ObservationIgnored public var rootComponents: [@MainActor () -> AnyView] = []
  /// Runs each time the shell connects to the sidecar, so that features load their own stores.
  @ObservationIgnored public var onConnect: [@MainActor (any ShellMessaging) async -> Void] = []

  private static let logger = Logger(subsystem: "app.freelens", category: "Shell")
  private static let hotbarStoreName = "lens-hotbar-store"
  private static let userStoreName = "lens-user-store"

  /// Counts the reloads. A page that keeps data of its own loads it again when this changes.
  public private(set) var reloadCount = 0
  @ObservationIgnored private var hotbarSync: CoreStoreSync?
  @ObservationIgnored private var userStoreSync: CoreStoreSync?
  @ObservationIgnored private var lastRoute: ShellRoute?
  @ObservationIgnored private var catalogTask: Task<Void, Never>?

  public init(
    navigator: Navigator = Navigator(), notifications: NotificationStore = NotificationStore(),
    sidebarStorage: SidebarStorage = SidebarStorage()
  ) {
    self.navigator = navigator
    self.notifications = notifications
    self.sidebarStorage = sidebarStorage
    commandPalette.attach(to: self)
  }

  // MARK: Connection

  /// Loads the hotbars, the preferences and the catalog from main, and follows their changes.
  public func connect(to messaging: any ShellMessaging) async {
    disconnect()
    self.messaging = messaging
    connectionGeneration += 1

    let hotbarSync = CoreStoreSync(configName: Self.hotbarStoreName, messaging: messaging) { [weak self] model in
      self?.applyHotbarStore(model)
    }
    let userStoreSync = CoreStoreSync(configName: Self.userStoreName, messaging: messaging) { [weak self] model in
      self?.applyUserStore(model)
    }
    self.hotbarSync = hotbarSync
    self.userStoreSync = userStoreSync
    for handler in onConnect {
      Task { await handler(messaging) }
    }

    catalogTask = Task { [weak self] in
      do {
        let items = try await messaging.messages(on: ShellChannels.catalogEntities)
        for try await payload in items {
          self?.applyCatalog(payload)
        }
      } catch {
        Self.logger.error("The catalog stopped: \(String(describing: error), privacy: .public)")
      }
    }

    // Each store loads on its own: the user store still loads when the hotbar store fails.
    for sync in [hotbarSync, userStoreSync] {
      do {
        try await sync.start()
      } catch {
        Self.logger.error(
          "Could not load \(sync.configName, privacy: .public): \(String(describing: error), privacy: .public)")
      }
    }
  }

  /// Connects the shell each time the sidecar is ready, and disconnects it each time the sidecar
  /// goes away, until the events end.
  public func follow(_ events: AsyncStream<ShellConnectionEvent>) async {
    for await event in events {
      switch event {
      case .connected(let messaging): await connect(to: messaging)
      case .disconnected: disconnect()
      }
    }
  }

  /// Loads the data of the window again, as Reload of the Electron app does for its page: the
  /// hotbars, the preferences and the catalog come from main again, and `reloadCount` changes for
  /// the pages that hold data of their own.
  public func reload() {
    reloadCount += 1
    guard let messaging else { return }
    Task { await connect(to: messaging) }
  }

  public func disconnect() {
    if messaging != nil { connectionGeneration += 1 }
    messaging = nil
    catalogTask?.cancel()
    catalogTask = nil
    let syncs = [hotbarSync, userStoreSync].compactMap { $0 }
    hotbarSync = nil
    userStoreSync = nil
    Task {
      for sync in syncs { await sync.stop() }
    }
  }

  func applyHotbarStore(_ json: JSONValue) {
    guard let data = try? json.serialized(), let model = try? JSONDecoder().decode(HotbarStoreModel.self, from: data)
    else {
      Self.logger.error("The hotbar store has a state the app cannot read")
      return
    }
    hotbarStore = model
  }

  func applyUserStore(_ json: JSONValue) {
    hotbarAutoHide = json["preferences"]?["hotbarAutoHide"] == .bool(true)
    zoom = ZoomSteps.stored(json["preferences"]?["zoom"]?.intValue)
    showTrayIcon = json["preferences"]?["showTrayIcon"] != .bool(false)
  }

  func applyCatalog(_ payload: JSONValue) {
    guard case .array(let items) = payload else {
      Self.logger.error("The catalog is not a list of entities")
      return
    }
    setEntities(items.compactMap(CatalogEntitySummary.init(json:)))
  }

  /// Replaces the catalog entities. An entity listed twice keeps its first place and its last data.
  public func setEntities(_ list: [CatalogEntitySummary]) {
    var ordered: [CatalogEntitySummary] = []
    var index: [String: Int] = [:]
    for entity in list {
      if let place = index[entity.uid] {
        ordered[place] = entity
      } else {
        index[entity.uid] = ordered.count
        ordered.append(entity)
      }
    }
    orderedEntities = ordered
    entities = Dictionary(ordered.map { ($0.uid, $0) }, uniquingKeysWith: { _, last in last })
    updateActiveEntity()
  }

  /// Replaces the hotbars, as main sends them.
  public func setHotbarStore(_ model: HotbarStoreModel) {
    hotbarStore = model
  }

  // MARK: Navigation

  /// Follows the page that is open, to mark the entity it belongs to.
  public func updateActiveEntity() {
    let route = navigator.current
    defer { lastRoute = route }
    if let clusterId = route.clusterId {
      activeEntityId = clusterId
      return
    }
    // Leaving the view of a cluster clears the active entity, as `ClusterView` does when it
    // closes in the Electron app.
    if lastRoute?.clusterId != nil {
      activeEntityId = nil
    }
    let general = entities.values.filter { $0.kind == "General" }.sorted { $0.uid < $1.uid }
    if let match = general.first(where: { entity in entity.path.map(route.matches(path:)) ?? false }) {
      activeEntityId = match.uid
    }
  }

  /// Opens an entity, as a click on its hotbar icon does.
  public func run(_ entity: CatalogEntitySummary) {
    switch entity.runAction {
    case .navigate(let route): navigator.navigate(to: route)
    case .openURL(let url): openURL(url)
    case .delegate: runDelegatedEntity(entity)
    }
  }

  // MARK: Hotbars

  public var activeHotbar: Hotbar? { hotbarStore.active }

  public func switchToNextHotbar() {
    changeHotbars { $0.switchToNext() }
  }

  public func switchToPreviousHotbar() {
    changeHotbars { $0.switchToPrevious() }
  }

  public func isInActiveHotbar(_ uid: String) -> Bool {
    activeHotbar?.hasEntity(uid) ?? false
  }

  public func addToActiveHotbar(_ entity: CatalogEntitySummary, at cellIndex: Int? = nil) {
    var result: Hotbar.AddResult?
    changeHotbars { store in store.updateActive { result = $0.addEntity(entity.hotbarEntity, at: cellIndex) } }
    report(result)
  }

  public func removeFromActiveHotbar(_ uid: String) {
    changeHotbars { store in store.updateActive { $0.removeEntity(uid) } }
  }

  public func toggleInActiveHotbar(_ entity: CatalogEntitySummary) {
    var result: Hotbar.AddResult?
    changeHotbars { store in store.updateActive { result = $0.toggleEntity(entity.hotbarEntity) } }
    report(result)
  }

  /// Removes the entity from every hotbar, as `removeEntityFromAllHotbars` does.
  public func removeFromAllHotbars(_ uid: String) {
    changeHotbars { store in
      for index in store.hotbars.indices {
        store.hotbars[index].removeEntity(uid)
      }
    }
  }

  /// The core items of the sidebar of a cluster, which the cluster feature builds from the state of
  /// the cluster.
  @ObservationIgnored public var builtInClusterSidebarItems: (@MainActor (String) -> [SidebarItemRegistration])?

  /// The items of the sidebar of a cluster before the features decorate them: the core items, then
  /// those of extensions.
  public func clusterSidebarItems(in clusterId: String) -> [SidebarItemRegistration] {
    (builtInClusterSidebarItems?(clusterId) ?? []) + clusterSidebarItems
  }

  /// Moves the item of a cell of the active hotbar to another cell.
  public func restackActiveHotbar(from: Int, to: Int) {
    changeHotbars { store in
      store.updateActive { hotbar in
        do {
          try hotbar.restack(from: from, to: to)
        } catch {
          Self.logger.error("Cannot move a hotbar item from \(from) to \(to)")
        }
      }
    }
  }

  private func report(_ result: Hotbar.AddResult?) {
    if result == .full {
      notifications.showError("Cannot have more than \(defaultHotbarCells) items pinned to a hotbar")
    }
  }

  func changeHotbars(_ change: (inout HotbarStoreModel) -> Void) {
    var store = hotbarStore
    change(&store)
    guard store != hotbarStore else { return }
    hotbarStore = store
    guard let hotbarSync, let data = try? JSONEncoder().encode(store), let json = try? JSONValue.parse(data) else {
      return
    }
    Task {
      do {
        try await hotbarSync.send(json)
      } catch {
        Self.logger.error("Could not send the hotbars: \(String(describing: error), privacy: .public)")
      }
    }
  }

  // MARK: Entity menu

  /// The context menu of an entity: Add to Hotbar or Remove from Hotbar, then the actions of the
  /// entity.
  public func menuItems(for entity: CatalogEntitySummary) -> [ObjectMenuItem] {
    [hotbarToggleItem(for: entity)] + entityMenuItems(entity)
  }

  public func hotbarToggleItem(for entity: CatalogEntitySummary) -> ObjectMenuItem {
    if isInActiveHotbar(entity.uid) {
      ObjectMenuItem(id: "remove-from-hotbar", title: "Remove from Hotbar", systemImage: "pin.slash") { [weak self] in
        self?.removeFromActiveHotbar(entity.uid)
      }
    } else {
      ObjectMenuItem(id: "add-to-hotbar", title: "Add to Hotbar", systemImage: "pin") { [weak self] in
        self?.addToActiveHotbar(entity)
      }
    }
  }
}

/// A change of the connection to the sidecar.
public enum ShellConnectionEvent: Sendable {
  case connected(any ShellMessaging)
  case disconnected
}
