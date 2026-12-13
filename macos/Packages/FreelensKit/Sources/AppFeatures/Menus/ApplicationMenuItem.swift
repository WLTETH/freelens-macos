/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import SidecarClient

/// An item of the application menu, as the `application-menu` channel of the sidecar sends it.
public indirect enum ApplicationMenuItem: Equatable, Sendable {
  case submenu(id: String, label: String, role: String?, children: [ApplicationMenuItem])
  /// An item that runs an action of the sidecar. `hidden` keeps the shortcut and leaves the item
  /// out of the menu.
  case action(id: String, label: String, shortcut: String?, hidden: Bool)
  /// An item that an Electron menu role runs. The system menus of macOS have the same actions.
  case osAction(role: String, label: String?, shortcut: String?, hidden: Bool)
  case separator

  /// The item of a payload, or `nil` when it is not one.
  public init?(json: JSONValue) {
    let label = json["label"]?.stringValue
    let shortcut = json["shortcut"]?.stringValue
    let hidden = json["visible"] == .bool(false)
    switch json["kind"]?.stringValue {
    case "submenu":
      guard let id = json["id"]?.stringValue, let label else { return nil }
      var children: [ApplicationMenuItem] = []
      if case .array(let list)? = json["children"] {
        children = list.compactMap(ApplicationMenuItem.init(json:))
      }
      self = .submenu(id: id, label: label, role: json["role"]?.stringValue, children: children)
    case "action":
      guard let id = json["id"]?.stringValue else { return nil }
      self = .action(id: id, label: label ?? id, shortcut: shortcut, hidden: hidden)
    case "os-action":
      guard let role = json["role"]?.stringValue else { return nil }
      self = .osAction(role: role, label: label, shortcut: shortcut, hidden: hidden)
    case "separator":
      self = .separator
    default:
      return nil
    }
  }

  /// The items of a payload: the top-level menus.
  public static func menus(from payload: JSONValue) -> [ApplicationMenuItem] {
    guard case .array(let list) = payload else { return [] }
    return list.compactMap(ApplicationMenuItem.init(json:))
  }

  var isSeparator: Bool { self == .separator }
}

/// The shape of the items of a menu in the native app.
public enum ApplicationMenuLayout {
  /// The items of the sidecar that the native app has in another place: the Settings window of the
  /// app owns Preferences and its shortcut Cmd+, as the system names it.
  static let nativeOwnedIDs: Set<String> = ["navigate-to-preferences"]

  /// The items to show in a native menu. The system menus have the actions of the Electron
  /// roles (Undo, Cut, Hide, Close and the others), so the roles are left out. A hidden item is
  /// left out as well. Separators that would lead, trail or repeat are dropped.
  public static func shown(_ items: [ApplicationMenuItem]) -> [ApplicationMenuItem] {
    var result: [ApplicationMenuItem] = []
    for item in items {
      switch item {
      case .osAction: continue
      case .action(let id, _, _, _) where nativeOwnedIDs.contains(id): continue
      case .action(_, _, _, let hidden) where hidden: continue
      case .separator:
        if let last = result.last, !last.isSeparator { result.append(item) }
      case .submenu(let id, let label, let role, let children):
        result.append(.submenu(id: id, label: label, role: role, children: shown(children)))
      case .action: result.append(item)
      }
    }
    while result.last?.isSeparator == true { result.removeLast() }
    return result
  }

  /// The File menu of the Electron app on macOS (`application-menu/main/menu-items/file`), which
  /// the native menu shows until the sidecar sends its own. SwiftUI drops a menu whose items are
  /// all empty at launch and does not add it again, so File must have items from the start.
  public static let launchFileMenu: [ApplicationMenuItem] = [
    .action(id: "add-cluster", label: "Add Cluster", shortcut: "CmdOrCtrl+Shift+A", hidden: false),
    .separator,
    .osAction(role: "close", label: "Close Window", shortcut: "Shift+Cmd+W", hidden: false),
  ]

  /// The items of the File menu: those of the sidecar, or those of the Electron menu while the
  /// sidecar has sent none (before it connects, and after it disconnects).
  public static func fileMenu(_ items: [ApplicationMenuItem]) -> [ApplicationMenuItem] {
    items.isEmpty ? launchFileMenu : items
  }

  /// The Close Window item of a File menu, or the one of the Electron menu when it has none.
  public static func closeWindowItem(in items: [ApplicationMenuItem]) -> (label: String, shortcut: String?) {
    closeItem(in: fileMenu(items)) ?? ("Close Window", "Shift+Cmd+W")
  }

  /// The Close Window item of the menu, which an Electron role runs, with its label and shortcut.
  public static func closeItem(in items: [ApplicationMenuItem]) -> (label: String, shortcut: String?)? {
    for case .osAction("close", let label, let shortcut, false) in items {
      return (label ?? "Close", shortcut)
    }
    return nil
  }

  /// The hidden actions with a shortcut, at any depth. The Electron menu keeps their shortcuts
  /// although it does not show them. A shortcut that a shown action has already is left out.
  public static func hiddenShortcuts(in items: [ApplicationMenuItem]) -> [(id: String, shortcut: ElectronAccelerator)] {
    var taken = Set<ElectronAccelerator>()
    func collectShown(_ items: [ApplicationMenuItem]) {
      for item in items {
        switch item {
        case .action(_, _, let shortcut?, false): if let value = ElectronAccelerator(shortcut) { taken.insert(value) }
        case .submenu(_, _, _, let children): collectShown(children)
        default: break
        }
      }
    }
    collectShown(items)

    var result: [(id: String, shortcut: ElectronAccelerator)] = []
    func collectHidden(_ items: [ApplicationMenuItem]) {
      for item in items {
        switch item {
        case .action(let id, _, let shortcut?, true):
          if let value = ElectronAccelerator(shortcut), taken.insert(value).inserted { result.append((id, value)) }
        case .submenu(_, _, _, let children): collectHidden(children)
        default: break
        }
      }
    }
    collectHidden(items)
    return result
  }
}
