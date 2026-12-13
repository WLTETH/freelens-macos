/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Observation
import SidecarClient

/// The application menu of the sidecar: the top-level menus and their items, kept up to date
/// when an extension or a feature changes them.
@MainActor
@Observable
public final class ApplicationMenuModel {
  public private(set) var menus: [ApplicationMenuItem] = []

  /// Actions the native app runs instead of the sidecar action, by item id. Back and Forward
  /// use it: the Electron action acts on the web contents of a window, which the sidecar has not.
  @ObservationIgnored public var localActions: [String: @MainActor () -> Void] = [:]
  /// Whether an item is enabled, by item id.
  @ObservationIgnored public var isEnabled: @MainActor (String) -> Bool = { _ in true }

  @ObservationIgnored private let channel = MenuChannel(items: "application-menu", click: "application-menu:click")

  public init() {}

  /// Follows the menu of the sidecar.
  public func connect(to messaging: any ShellMessaging) {
    channel.connect(to: messaging) { [weak self] in self?.apply($0) }
  }

  public func disconnect() {
    channel.disconnect()
    menus = []
  }

  func apply(_ payload: JSONValue) {
    menus = ApplicationMenuItem.menus(from: payload)
  }

  /// The items of the top-level menu with the id (`mac`, `file`, `edit`, `view`, `help`).
  public func items(inMenu id: String) -> [ApplicationMenuItem] {
    for case .submenu(let menuId, _, _, let children) in menus where menuId == id {
      return children
    }
    return []
  }

  /// Runs the action of an item: the local one when the native app has one, else the one of the
  /// sidecar.
  public func click(_ id: String) {
    if let local = localActions[id] {
      local()
    } else {
      channel.click(id)
    }
  }
}
