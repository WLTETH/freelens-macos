/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation
import SidecarClient

/// `DockTabStore` of the Electron app: what the tabs of one kind keep, by tab id, under one key of
/// the local storage of a cluster. One value serves a key of a cluster, so that two tabs never
/// write over each other.
@MainActor
final class DockTabData {
  private var stored: [String: JSONValue] = [:]
  private var isLoaded = false
  /// What changed before the stored entries could be read; `.some(nil)` removes.
  private var pending: [String: JSONValue?] = [:]
  private var last: Task<Void, Never>?
  private let key: String
  private let storage: FrameStorage

  init(key: String, storage: FrameStorage) {
    self.key = key
    self.storage = storage
  }

  private static var all: [String: DockTabData] = [:]

  static func of(_ key: String, context: DockContext) -> DockTabData {
    let id = "\(ObjectIdentifier(context.center).hashValue)/\(context.clusterId)/\(key)"
    if let data = all[id] { return data }
    let data = DockTabData(key: key, storage: context.storage)
    all[id] = data
    return data
  }

  private func load() async {
    guard !isLoaded, let read = await storage.read(key), !isLoaded else { return }
    if case .object(let members)? = read { stored = members }
    for (id, value) in pending { stored[id] = value }
    pending = [:]
    isLoaded = true
  }

  /// The entry of a tab: `nil` when the storage cannot be read, `.some(nil)` when it has none.
  func entry(_ tabId: String) async -> JSONValue?? {
    await load()
    if let changed = pending[tabId] { return .some(changed) }
    return isLoaded ? .some(stored[tabId]) : nil
  }

  /// Every entry, `nil` when the storage cannot be read.
  func entries() async -> [String: JSONValue]? {
    await load()
    return isLoaded ? stored : nil
  }

  func set(_ tabId: String, _ value: JSONValue?) {
    if isLoaded { stored[tabId] = value } else { pending[tabId] = .some(value) }
    let previous = last
    last = Task {
      await previous?.value
      await load()
      // Without the stored entries, a write would drop those of the other tabs.
      guard isLoaded else { return }
      await storage.write(stored.isEmpty ? nil : .object(stored), for: key)
    }
  }

  func flush() async { await last?.value }
}
