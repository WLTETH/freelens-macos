/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import DesignSystem
import Observation
import SwiftUI

/// The place of the dock in the window.
@MainActor
public protocol ShellDock: AnyObject {
  /// The page of a route with the dock below it.
  func frame(_ content: AnyView, route: ShellRoute) -> AnyView
  /// The dock of the route covers the whole frame, the sidebar included.
  func fillsWindow(route: ShellRoute) -> Bool
}

/// The docks of the clusters, and the kinds of tab they show.
@MainActor
public final class DockCenter: ShellDock {
  public private(set) weak var shell: ShellModel?
  public private(set) weak var frame: ClusterFrameModel?
  public private(set) weak var resources: ClusterResources?
  let kinds: [DockTabKind]
  /// The close confirmations.
  let confirm: ConfirmPresenter
  private var stores: [String: DockStore] = [:]
  private let persistence: (@MainActor (String) -> any DockPersistence)?

  init(
    kinds: [DockTabKind] = DockTabKinds.all, shell: ShellModel? = nil, frame: ClusterFrameModel? = nil,
    resources: ClusterResources? = nil, persistence: (@MainActor (String) -> any DockPersistence)? = nil
  ) {
    self.kinds = kinds
    self.shell = shell
    self.frame = frame
    self.resources = resources
    self.persistence = persistence
    confirm = ConfirmPresenter(notifications: shell?.notifications)
    for kind in kinds { kind.install(self) }
  }

  /// The dock of a cluster. It lasts as long as the app.
  public func store(for clusterId: String) -> DockStore {
    if let store = stores[clusterId] { return store }
    let store = DockStore(
      clusterId: clusterId,
      persistence: persistence?(clusterId) ?? DockStoragePersistence(storage: storage(for: clusterId)))
    store.center = self
    stores[clusterId] = store
    followConnection(of: clusterId, wasDisconnected: frame?.state(of: clusterId).disconnected ?? true)
    return store
  }

  private func followConnection(of clusterId: String, wasDisconnected: Bool) {
    guard let frame else { return }
    let isDisconnected = frame.state(of: clusterId).disconnected
    withObservationTracking {
      _ = frame.state(of: clusterId)
    } onChange: { [weak self] in
      Task { @MainActor in self?.followConnection(of: clusterId, wasDisconnected: isDisconnected) }
    }
    if isDisconnected, !wasDisconnected {
      for kind in kinds { kind.onDisconnect(clusterId) }
    }
  }

  /// The dock of the cluster that shows, for an action of one of its pages.
  public var activeStore: DockStore? { shell?.navigator.current.clusterId.map(store(for:)) }

  public func storage(for clusterId: String) -> FrameStorage {
    FrameStorage(clusterId: clusterId) { @MainActor [weak self] in self?.resources?.messaging }
  }

  public func kind(for tab: DockTab) -> DockTabKind? {
    kinds.first { $0.kind == tab.kind && $0.matches(tab) }
  }

  var newTabItems: [DockNewTabItem] {
    kinds.compactMap(\.newTab).sorted { $0.orderNumber < $1.orderNumber }
  }

  // MARK: ShellDock

  private func shownStore(_ route: ShellRoute) -> DockStore? {
    guard let clusterId = route.clusterId, frame?.isReady(clusterId) == true else { return nil }
    return store(for: clusterId)
  }

  public func frame(_ content: AnyView, route: ShellRoute) -> AnyView {
    AnyView(DockFrame(content: content, store: shownStore(route), confirm: confirm))
  }

  public func fillsWindow(route: ShellRoute) -> Bool {
    guard let store = shownStore(route) else { return false }
    return store.fullSize && store.isOpen
  }
}
