/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation
import SidecarClient

/// Where the forwards of a cluster are kept between runs.
protocol PortForwardPersistence: Sendable {
  /// The saved forwards, `nil` when nothing was saved or the storage cannot be read.
  func load() async -> [ForwardedPort]?
  func save(_ forwards: [ForwardedPort]) async
}

/// The `port_forwards` entry of the local storage of the cluster frame. Other entries of the file
/// stay as they are.
struct FrameStoragePersistence: PortForwardPersistence {
  static let key = "port_forwards"

  private let storage: FrameStorage

  init(clusterId: String, messaging: any ShellMessaging) {
    storage = FrameStorage(clusterId: clusterId) { messaging }
  }

  func load() async -> [ForwardedPort]? {
    guard case .array(let entries)?? = await storage.read(Self.key) else { return nil }
    return entries.compactMap(ForwardedPort.init(stored:))
  }

  func save(_ forwards: [ForwardedPort]) async {
    await storage.write(.array(forwards.map(\.stored)), for: Self.key)
  }
}

/// Keeps the forwards in memory only, for a cluster whose storage is not reachable and for tests.
actor MemoryPortForwardPersistence: PortForwardPersistence {
  private var forwards: [ForwardedPort]?

  init(_ forwards: [ForwardedPort]? = nil) { self.forwards = forwards }

  func load() async -> [ForwardedPort]? { forwards }
  func save(_ forwards: [ForwardedPort]) async { self.forwards = forwards }
}
