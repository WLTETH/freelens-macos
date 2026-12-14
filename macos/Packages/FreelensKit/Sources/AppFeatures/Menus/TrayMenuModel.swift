/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Observation
import SidecarClient

/// An item of the tray menu, as the `tray-menu` channel of the sidecar sends it.
public struct TrayMenuItem: Equatable, Sendable, Identifiable {
  public var id: String
  public var parentId: String?
  public var isEnabled: Bool
  public var label: String?
  public var tooltip: String?
  public var isSeparator: Bool

  public init?(json: JSONValue) {
    guard let id = json["id"]?.stringValue else { return nil }
    self.id = id
    parentId = json["parentId"]?.stringValue
    isEnabled = json["enabled"] != .bool(false)
    label = json["label"]?.stringValue
    tooltip = json["tooltip"]?.stringValue
    isSeparator = json["separator"] == .bool(true)
  }

  public init(
    id: String, parentId: String? = nil, isEnabled: Bool = true, label: String? = nil, tooltip: String? = nil,
    isSeparator: Bool = false
  ) {
    self.id = id
    self.parentId = parentId
    self.isEnabled = isEnabled
    self.label = label
    self.tooltip = tooltip
    self.isSeparator = isSeparator
  }
}

/// The tray menu of the sidecar, which the app shows as a menu bar extra.
@MainActor
@Observable
public final class TrayMenuModel {
  /// All visible items in their order.
  public private(set) var items: [TrayMenuItem] = []

  /// Actions the native app runs instead of the sidecar action, by item id. Open and Quit use
  /// it: the sidecar has no window to open, and quitting it must end the app.
  @ObservationIgnored public var localActions: [String: @MainActor () -> Void] = [:]

  @ObservationIgnored private let channel = MenuChannel(items: "tray-menu", click: "tray-menu:click")

  public init() {}

  /// Follows the menu of the sidecar.
  public func connect(to messaging: any ShellMessaging) {
    channel.connect(to: messaging) { [weak self] in self?.apply($0) }
  }

  public func disconnect() {
    channel.disconnect()
    items = []
  }

  func apply(_ payload: JSONValue) {
    guard case .array(let list) = payload else { return }
    items = list.compactMap(TrayMenuItem.init(json:))
  }

  /// The items below `parentId`, or the top-level items for `nil`.
  public func children(of parentId: String?) -> [TrayMenuItem] {
    items.filter { $0.parentId == parentId }
  }

  public func hasChildren(_ id: String) -> Bool {
    items.contains { $0.parentId == id }
  }

  /// Runs the action of an enabled item: the local one when the native app has one, else the one
  /// of the sidecar.
  public func click(_ id: String) {
    guard items.first(where: { $0.id == id })?.isEnabled ?? true else { return }
    if let local = localActions[id] {
      local()
    } else {
      channel.click(id)
    }
  }
}
