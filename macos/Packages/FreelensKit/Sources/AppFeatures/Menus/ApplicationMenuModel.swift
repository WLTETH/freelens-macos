/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import AppKit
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

  @ObservationIgnored private var monitor: Any?
  @ObservationIgnored private let channel = MenuChannel(items: "application-menu", click: "application-menu:click")

  public init() {}

  /// Runs the hidden items of the menu when their shortcut is pressed in a window of the app.
  /// A hidden SwiftUI button does not take shortcuts, so a local monitor of key events does.
  public func startHiddenShortcuts() {
    guard monitor == nil else { return }
    monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
      // AppKit calls the handler on the main thread.
      nonisolated(unsafe) let pressed = event
      let handled = MainActor.assumeIsolated {
        guard let self, let id = self.hiddenShortcutID(for: pressed) else { return false }
        self.click(id)
        return true
      }
      return handled ? nil : event
    }
  }

  func hiddenShortcutID(for event: NSEvent) -> String? {
    HiddenShortcutMatcher.match(
      key: event.charactersIgnoringModifiers ?? "", flags: event.modifierFlags,
      in: ApplicationMenuLayout.hiddenShortcuts(in: menus))
  }

  /// Sets the items that the window runs itself: Back and Forward (the history of the window),
  /// Reload (the data of the window) and Command Palette. The sidecar has no window for them.
  public func useLocalActions(of shell: ShellModel) {
    let navigator = shell.navigator
    localActions["go-back"] = { navigator.goBack() }
    localActions["go-forward"] = { navigator.goForward() }
    // The Electron action reloads the web contents of the window. The native window has none:
    // Reload loads the data of the window again from the sidecar.
    localActions["reload"] = { [weak shell] in shell?.reload() }
    localActions["open-command-palette"] = { [weak shell] in shell?.commandPalette.open() }
    isEnabled = { id in
      switch id {
      case "go-back": navigator.canGoBack
      case "go-forward": navigator.canGoForward
      default: true
      }
    }
  }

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
