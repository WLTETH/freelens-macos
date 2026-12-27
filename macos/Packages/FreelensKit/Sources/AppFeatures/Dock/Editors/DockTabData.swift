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
  /// Changes that the storage has not taken yet.
  private var isDirty = false
  private var writer: Task<Void, Never>?
  private let retry: Duration
  private let key: String
  private let storage: FrameStorage

  init(key: String, storage: FrameStorage, retry: Duration = .seconds(1)) {
    self.retry = retry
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
    isDirty = true
    guard writer == nil else { return }
    writer = Task {
      // A write can fail, as while the sidecar restarts: it runs again until the storage takes it.
      while isDirty {
        await load()
        // Without the stored entries, a write would drop those of the other tabs.
        if isLoaded {
          isDirty = false
          if await storage.write(stored.isEmpty ? nil : .object(stored), for: key) { continue }
          isDirty = true
        }
        try? await Task.sleep(for: retry)
      }
      writer = nil
    }
  }

  /// Waits until the storage has what `data` holds, but no longer than `limit`.
  static func flush(_ data: [DockTabData]? = nil, within limit: Duration) async {
    let data = data ?? Array(all.values)
    let deadline = ContinuousClock.now + limit
    while data.contains(where: { $0.writer != nil }), ContinuousClock.now < deadline {
      try? await Task.sleep(for: .milliseconds(20))
    }
  }
}

/// The writes of the dock tabs that are under way, for the app to wait for before it quits.
public enum DockWrites {
  @MainActor public static func flush(within limit: Duration) async {
    await DockTabData.flush(within: limit)
  }
}
