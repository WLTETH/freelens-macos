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

/// The `port_forwards` entry of the local storage of the cluster frame: the file
/// `lens-local-storage/<clusterId>.json` of the Electron app, which main reads and writes through the
/// request channels `read-frame-local-storage` and `write-frame-local-storage`. Other entries of the
/// file stay as they are.
actor FrameStoragePersistence: PortForwardPersistence {
  static let key = "port_forwards"
  static let readChannel = "read-frame-local-storage"
  static let writeChannel = "write-frame-local-storage"

  private let clusterId: String
  private let messaging: any ShellMessaging

  init(clusterId: String, messaging: any ShellMessaging) {
    self.clusterId = clusterId
    self.messaging = messaging
  }

  private var storage: JSONValue { .object(["type": "cluster", "clusterId": .string(clusterId)]) }

  /// The whole state of the file, `nil` when main cannot read it.
  private func readState() async -> [String: JSONValue]? {
    guard let answer = try? await messaging.request(Self.readChannel, payload: storage),
      answer["callWasSuccessful"] == .bool(true), case .object(let state)? = answer["response"]
    else { return nil }
    return state
  }

  func load() async -> [ForwardedPort]? {
    guard let state = await readState(), case .array(let entries)? = state[Self.key] else { return nil }
    return entries.compactMap(ForwardedPort.init(stored:))
  }

  func save(_ forwards: [ForwardedPort]) async {
    // A file that cannot be read is not written over: its other entries would be lost.
    guard var state = await readState() else { return }
    state[Self.key] = .array(forwards.map(\.stored))
    _ = try? await messaging.request(
      Self.writeChannel, payload: .object(["storage": storage, "state": .object(state)]))
  }
}

/// Keeps the forwards in memory only, for a cluster whose storage is not reachable and for tests.
actor MemoryPortForwardPersistence: PortForwardPersistence {
  private var forwards: [ForwardedPort]?

  init(_ forwards: [ForwardedPort]? = nil) { self.forwards = forwards }

  func load() async -> [ForwardedPort]? { forwards }
  func save(_ forwards: [ForwardedPort]) async { self.forwards = forwards }
}
