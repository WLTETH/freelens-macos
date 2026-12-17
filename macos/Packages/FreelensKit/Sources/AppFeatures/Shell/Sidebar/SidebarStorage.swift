/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation
import Observation

/// The width of a sidebar and which of its items are open, as `sidebar-storage.injectable.ts`
/// keeps them.
public struct SidebarStorageState: Codable, Hashable, Sendable {
  public var width: Double
  public var expanded: [String: Bool]

  public init(width: Double = ShellSidebarWidth.default, expanded: [String: Bool] = [:]) {
    self.width = width
    self.expanded = expanded
  }
}

/// The sidebar state of each frame. The Electron app keeps the storage of a frame per cluster
/// (`lens-local-storage/<clusterId>.json`), so every cluster has its own sidebar width and open
/// items, and the pages outside clusters share one more.
@MainActor
@Observable
public final class SidebarStorage {
  /// The scope of the pages outside clusters.
  public static let appScope = "app"

  @ObservationIgnored private let defaults: UserDefaults
  private var states: [String: SidebarStorageState] = [:]

  public init(defaults: UserDefaults = .standard) {
    self.defaults = defaults
  }

  /// The scope of the sidebar of a route: its cluster, or the pages outside clusters.
  public static func scope(for route: ShellRoute) -> String {
    route.clusterId ?? appScope
  }

  public func state(for scope: String) -> SidebarStorageState {
    if let state = states[scope] {
      return state
    }
    let key = Self.key(scope)
    guard let data = defaults.data(forKey: key),
      let state = try? JSONDecoder().decode(SidebarStorageState.self, from: data)
    else { return SidebarStorageState() }
    return state
  }

  public func setWidth(_ width: Double, for scope: String) {
    update(scope) { $0.width = width }
  }

  public func isExpanded(_ id: String, in scope: String) -> Bool {
    state(for: scope).expanded[id] ?? false
  }

  public func toggleExpanded(_ id: String, in scope: String) {
    update(scope) { $0.expanded[id] = !($0.expanded[id] ?? false) }
  }

  private func update(_ scope: String, _ change: (inout SidebarStorageState) -> Void) {
    var state = state(for: scope)
    change(&state)
    guard state != states[scope] else { return }
    states[scope] = state
    if let data = try? JSONEncoder().encode(state) {
      defaults.set(data, forKey: Self.key(scope))
    }
  }

  static func key(_ scope: String) -> String {
    "sidebar.\(scope)"
  }
}
