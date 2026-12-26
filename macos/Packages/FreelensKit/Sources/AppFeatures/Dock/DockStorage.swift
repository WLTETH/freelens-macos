/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import SidecarClient

/// Where the state of the dock of one cluster is kept.
protocol DockPersistence: Sendable {
  /// `nil` when it cannot be read, `.some(nil)` when nothing was saved.
  func load() async -> JSONValue??
  /// `nil` removes the saved state.
  func save(_ state: JSONValue?) async
}

struct DockStoragePersistence: DockPersistence {
  static let key = "dock"
  let storage: FrameStorage

  func load() async -> JSONValue?? { await storage.read(Self.key) }
  func save(_ state: JSONValue?) async { await storage.write(state, for: Self.key) }
}
