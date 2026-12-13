/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation
import Observation
import SwiftUI

/// The favorites of the cluster sidebar: the pins of its items, the Favorites group with a copy of
/// each pinned item, and the overview page that orders and removes them.
@MainActor
@Observable
public final class FavoritesFeature {
  public let shell: ShellModel
  public let state = SyncedCoreStore(configName: FavoritesStore.configName)
  /// `lens-user-store`, for the saved place of Favorites in the sidebar.
  let userStore: SyncedCoreStore

  /// The path of the overview page in the frame of a cluster.
  public static let overviewPage = "/favorites"
  static let overviewItemId = "favorites-overview-sidebar-item"

  public var store: FavoritesStore { FavoritesStore(store: state) }

  /// - Parameter userStore: The copy of `lens-user-store` that another feature keeps, if one does.
  ///   Without it, the feature loads its own.
  public init(shell: ShellModel, userStore: SyncedCoreStore? = nil) {
    self.shell = shell
    let ownsUserStore = userStore == nil
    self.userStore = userStore ?? SyncedCoreStore(configName: UserPreferencesAccess.configName)
    shell.sidebarFavorites = SidebarFavorites(
      isFavorite: { [weak self] id in self?.store.has(id) ?? false },
      canPin: { node in node.registration.parentId != nil && node.id != Self.overviewItemId },
      toggle: { [weak self] node in
        guard let self else { return }
        self.store.toggle(node.registration, allItems: self.sidebarItems)
      })
    shell.decorateClusterSidebarItems = { [weak self] items in
      self?.withFavorites(items) ?? items
    }
    shell.pageProviders.insert(FavoritesPageProvider(feature: self), at: 0)
    shell.onConnect.append { [weak self] messaging in
      guard let self else { return }
      async let favorites: Void = self.state.connect(to: messaging)
      async let user: Void = ownsUserStore ? self.userStore.connect(to: messaging) : ()
      _ = await (favorites, user)
    }
  }

  /// The items of the sidebar with the Favorites group: Overview, then a copy of each pinned item
  /// that the sidebar has, which opens the same page, by the order of the favorites.
  func withFavorites(_ items: [SidebarItemRegistration]) -> [SidebarItemRegistration] {
    let own: Set<String> = [FavoritesStore.sidebarItemId, Self.overviewItemId]
    let natural = items.filter { !$0.id.hasPrefix(FavoritesStore.clonePrefix) && !own.contains($0.id) }
    let route = shell.navigator.current
    let order = UserPreferencesAccess(store: userStore).clusterPageMenuOrder
    var result = natural
    result.append(
      SidebarItemRegistration(
        id: FavoritesStore.sidebarItemId, title: "Favorites", systemImage: "star",
        orderNumber: order[FavoritesStore.sidebarItemId] ?? 0, action: {}))
    result.append(
      SidebarItemRegistration(
        id: Self.overviewItemId, parentId: FavoritesStore.sidebarItemId, title: "Overview", orderNumber: 10,
        isActive: route.clusterPage == Self.overviewPage
      ) { [weak self] in
        guard let self, let clusterId = self.shell.navigator.current.clusterId else { return }
        self.shell.navigator.navigate(toClusterPage: Self.overviewPage, in: clusterId)
      })
    let useShortNames = store.useShortNames
    for favorite in store.items {
      guard let original = natural.first(where: { $0.id == favorite.id }) else { continue }
      var copy = original
      copy.id = FavoritesStore.clonePrefix + favorite.id
      copy.parentId = FavoritesStore.sidebarItemId
      copy.title = useShortNames ? original.title : favorite.title
      copy.isHiddenInTree = false
      copy.orderNumber = favorite.order
      copy.orderKey = nil
      copy.orderNumberInBlock = nil
      result.append(copy)
      result += pinnedChildren(of: original, under: copy.id, in: natural)
    }
    return result
  }

  /// Copies of the children of a pinned item, and of theirs, shown under its copy even when the
  /// tree hides them, as `asPinned` does in Electron. Each copy keeps the id of its item after the
  /// id of the copy of its parent, so that the ids stay unique.
  private func pinnedChildren(
    of item: SidebarItemRegistration, under parentId: String, in items: [SidebarItemRegistration]
  ) -> [SidebarItemRegistration] {
    items.filter { $0.parentId == item.id }.flatMap { child in
      var copy = child
      copy.id = parentId + FavoritesStore.childSeparator + child.id
      copy.parentId = parentId
      copy.isHiddenInTree = false
      return [copy] + pinnedChildren(of: child, under: copy.id, in: items)
    }
  }

  /// The items the sidebar of the open cluster has, core items included, before the Favorites
  /// group is added.
  var sidebarItems: [SidebarItemRegistration] {
    guard let clusterId = shell.navigator.current.clusterId else { return shell.clusterSidebarItems }
    return shell.clusterSidebarItems(in: clusterId)
  }

  /// Whether the favorite is an item the sidebar of this cluster has.
  func isAvailable(_ favorite: FavoriteItem) -> Bool {
    sidebarItems.contains { $0.id == favorite.id }
  }

  /// Opens the page of a favorite, as a click on its item does.
  func open(_ favorite: FavoriteItem) {
    sidebarItems.first { $0.id == favorite.id }?.action()
  }
}

/// Shows the overview of the favorites for its page in the frame of a cluster.
@MainActor
struct FavoritesPageProvider: ShellPageProvider {
  let feature: FavoritesFeature

  func content(for route: ShellRoute, model: ShellModel) -> AnyView? {
    guard case .cluster(_, let page) = route, page == FavoritesFeature.overviewPage else { return nil }
    return AnyView(FavoritesOverviewView(feature: feature))
  }
}
