/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import SidecarClient

/// A tab of the dock, as the Electron app stores it: the four common fields, and whatever else the
/// kind of the tab keeps in it, such as `node` or `nodeDrain`.
public struct DockTab: Identifiable, Equatable, Sendable {
  public var id: String
  /// The `kind` of `TabKind`, such as `terminal` or `pod-logs`.
  public var kind: String
  public var title: String
  /// A pinned tab cannot be closed.
  public var pinned: Bool
  /// The other fields of the stored tab.
  public var extra: [String: JSONValue]

  public init(id: String, kind: String, title: String, pinned: Bool = false, extra: [String: JSONValue] = [:]) {
    self.id = id
    self.kind = kind
    self.title = title
    self.pinned = pinned
    self.extra = extra
  }

  public init?(stored: JSONValue) {
    guard case .object(var members) = stored, let id = members["id"]?.stringValue,
      let kind = members["kind"]?.stringValue
    else { return nil }
    let title = members["title"]?.stringValue ?? kind
    let pinned = members["pinned"] == .bool(true)
    for key in ["id", "kind", "title", "pinned"] { members[key] = nil }
    self.init(id: id, kind: kind, title: title, pinned: pinned, extra: members)
  }

  public var stored: JSONValue {
    var members = extra
    members["id"] = .string(id)
    members["kind"] = .string(kind)
    members["title"] = .string(title)
    members["pinned"] = .bool(pinned)
    return .object(members)
  }
}

/// `DockStorageState`: what the Electron app saves of the dock under the key `dock`.
struct DockState: Equatable, Sendable {
  static let minHeight: Double = 100

  var height: Double = 300
  var tabs = [DockTab(id: "terminal", kind: "terminal", title: "Terminal")]
  var selectedTabId: String?
  var isOpen = false

  init() {}

  /// A missing field keeps its default.
  init(stored: JSONValue) {
    self.init()
    if case .number(let height)? = stored["height"] { self.height = height }
    if case .array(let tabs)? = stored["tabs"] { self.tabs = tabs.compactMap(DockTab.init(stored:)) }
    selectedTabId = stored["selectedTabId"]?.stringValue
    isOpen = stored["isOpen"] == .bool(true)
  }

  var stored: JSONValue {
    var members: [String: JSONValue] = [
      "height": .number(height), "tabs": .array(tabs.map(\.stored)), "isOpen": .bool(isOpen),
    ]
    if let selectedTabId { members["selectedTabId"] = .string(selectedTabId) }
    return .object(members)
  }
}
