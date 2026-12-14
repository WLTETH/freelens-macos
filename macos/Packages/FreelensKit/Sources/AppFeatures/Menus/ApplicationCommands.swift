/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import AppKit
import SwiftUI

/// The application menu of the Electron app as SwiftUI commands. The app menu, File, View and
/// Help take the items of the sidecar. File has the items of the Electron File menu from launch,
/// because SwiftUI drops a menu that starts empty and does not add it again when items arrive.
/// The system keeps the actions of the Electron roles (Edit, Hide, Services, Full Screen), which
/// are the same on macOS. Close Window has the shortcut of the Electron menu. The hidden shortcuts of the menu run through `HiddenShortcutMonitor`.
///
/// Each item asks the sidecar to run its action, as the Electron menu does, except those the
/// model runs locally.
public struct ApplicationCommands: Commands {
  let model: ApplicationMenuModel

  public init(model: ApplicationMenuModel) {
    self.model = model
  }

  public var body: some Commands {
    CommandGroup(replacing: .appInfo) { MenuSlotView(model: model, slot: .appInfo) }
    CommandGroup(after: .appSettings) { MenuSlotView(model: model, slot: .appExtras) }
    CommandGroup(replacing: .appTermination) { MenuSlotView(model: model, slot: .appTermination) }
    // Close Window shares the group of the File items: each group of the system menu adds a
    // separator, so a group of its own would show two between Add Cluster and Close Window.
    CommandGroup(replacing: .newItem) {
      MenuSlotView(model: model, slot: .file)
      Divider()
      CloseWindowItemView(model: model)
    }
    CommandGroup(replacing: .saveItem) {}
    CommandGroup(after: .pasteboard) { MenuSlotView(model: model, slot: .edit) }
    CommandGroup(before: .toolbar) { MenuSlotView(model: model, slot: .view) }
    CommandGroup(replacing: .help) { MenuSlotView(model: model, slot: .help) }
  }
}

/// A place in the system menus that takes items of the sidecar.
public enum MenuSlot: Sendable {
  case appInfo, appExtras, appTermination, file, edit, view, help

  /// The items of the slot in the menu of the sidecar.
  @MainActor
  public func items(in model: ApplicationMenuModel) -> [ApplicationMenuItem] {
    switch self {
    case .appInfo: Self.mac(model, ids: ["about"])
    case .appExtras: Self.mac(model, excluding: ["about", "quit"])
    case .appTermination: Self.mac(model, ids: ["quit"])
    case .file: ApplicationMenuLayout.shown(ApplicationMenuLayout.fileMenu(model.items(inMenu: "file")))
    case .edit: ApplicationMenuLayout.shown(model.items(inMenu: "edit"))
    case .view: ApplicationMenuLayout.shown(model.items(inMenu: "view"))
    case .help: ApplicationMenuLayout.shown(model.items(inMenu: "help"))
    }
  }

  @MainActor
  private static func mac(
    _ model: ApplicationMenuModel, ids: Set<String>? = nil, excluding: Set<String> = []
  ) -> [ApplicationMenuItem] {
    ApplicationMenuLayout.shown(model.items(inMenu: "mac")).filter { item in
      switch item {
      case .action(let id, _, _, _), .submenu(let id, _, _, _):
        (ids?.contains(id) ?? true) && !excluding.contains(id)
      default: false
      }
    }
  }
}

/// The items of a slot. The view reads the model in its own body, so that it shows the items again
/// when they arrive or change: a `Commands` body is not tracked for changes.
struct MenuSlotView: View {
  let model: ApplicationMenuModel
  let slot: MenuSlot

  var body: some View {
    ApplicationMenuItemsView(model: model, items: slot.items(in: model))
  }
}

/// Close Window, which an Electron role runs. It is always there, as in the Electron menu on
/// macOS, so that the File menu is never empty.
struct CloseWindowItemView: View {
  let model: ApplicationMenuModel

  var body: some View {
    let close = ApplicationMenuLayout.closeWindowItem(in: model.items(inMenu: "file"))
    Button(close.label) { NSApp.keyWindow?.performClose(nil) }
      .acceleratorShortcut(close.shortcut)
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
