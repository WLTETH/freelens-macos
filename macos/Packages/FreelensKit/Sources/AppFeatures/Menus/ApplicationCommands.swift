/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import AppKit
import SwiftUI

/// The application menu of the Electron app as SwiftUI commands. The app menu, File, View and
/// Help take the items of the sidecar; the system keeps the actions of the Electron roles (Edit,
/// Hide, Services, Full Screen), which are the same on macOS. Close Window has the shortcut of
/// the Electron menu. The hidden shortcuts of the menu run through `HiddenShortcutMonitor`.
///
/// Each item asks the sidecar to run its action, as the Electron menu does, except those the
/// model runs locally.
public struct ApplicationCommands: Commands {
  let model: ApplicationMenuModel

  public init(model: ApplicationMenuModel) {
    self.model = model
  }

  public var body: some Commands {
    CommandGroup(replacing: .appInfo) {
      ApplicationMenuItemsView(model: model, items: macItems(ids: ["about"]))
    }
    CommandGroup(after: .appSettings) {
      ApplicationMenuItemsView(model: model, items: macItems(excluding: ["about", "quit"]))
    }
    CommandGroup(replacing: .appTermination) {
      ApplicationMenuItemsView(model: model, items: macItems(ids: ["quit"]))
    }
    CommandGroup(replacing: .newItem) {
      ApplicationMenuItemsView(model: model, items: ApplicationMenuLayout.shown(model.items(inMenu: "file")))
    }
    CommandGroup(replacing: .saveItem) {
      if let close = ApplicationMenuLayout.closeItem(in: model.items(inMenu: "file")) {
        Button(close.label) { NSApp.keyWindow?.performClose(nil) }
          .acceleratorShortcut(close.shortcut)
      }
    }
    CommandGroup(after: .pasteboard) {
      ApplicationMenuItemsView(model: model, items: ApplicationMenuLayout.shown(model.items(inMenu: "edit")))
    }
    CommandGroup(before: .toolbar) {
      ApplicationMenuItemsView(model: model, items: ApplicationMenuLayout.shown(model.items(inMenu: "view")))
    }
    CommandGroup(replacing: .help) {
      ApplicationMenuItemsView(model: model, items: ApplicationMenuLayout.shown(model.items(inMenu: "help")))
    }
  }

  private func macItems(ids: Set<String>? = nil, excluding: Set<String> = []) -> [ApplicationMenuItem] {
    ApplicationMenuLayout.shown(model.items(inMenu: "mac")).filter { item in
      switch item {
      case .action(let id, _, _, _), .submenu(let id, _, _, _):
        (ids?.contains(id) ?? true) && !excluding.contains(id)
      default: false
      }
    }
  }
}

/// The items of a menu.
struct ApplicationMenuItemsView: View {
  let model: ApplicationMenuModel
  let items: [ApplicationMenuItem]

  var body: some View {
    ForEach(Array(items.enumerated()), id: \.offset) { _, item in
      switch item {
      case .action(let id, let label, let shortcut, _):
        Button(label) { model.click(id) }
          .acceleratorShortcut(shortcut)
          .disabled(!model.isEnabled(id))
      case .submenu(_, let label, _, let children):
        Menu(label) { ApplicationMenuItemsView(model: model, items: children) }
      case .separator:
        Divider()
      case .osAction:
        EmptyView()
      }
    }
  }
}

extension View {
  /// Adds the keyboard shortcut of an Electron accelerator, if it has one the app can show.
  @ViewBuilder
  func acceleratorShortcut(_ accelerator: String?) -> some View {
    if let accelerator, let value = ElectronAccelerator(accelerator) {
      keyboardShortcut(value.keyEquivalent, modifiers: value.eventModifiers)
    } else {
      self
    }
  }
}
