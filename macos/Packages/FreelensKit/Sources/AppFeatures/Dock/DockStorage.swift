/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import SidecarClient

/// The local storage of a cluster frame: the file `lens-local-storage/<clusterId>.json` of the
/// Electron app, which main reads and writes through the request channels
/// `read-frame-local-storage` and `write-frame-local-storage`. The dock keeps its own state under
/// `dock`, and a kind of tab keeps the data of its tabs under its own key. The writes through one
/// storage happen one after another, and the other entries of the file stay as they are.
public actor DockStorage {
  private static let readChannel = "read-frame-local-storage"
  private static let writeChannel = "write-frame-local-storage"

  private let clusterId: String
  private let messaging: @Sendable () async -> (any ShellMessaging)?
  private var last: Task<Void, Never>?

  public init(clusterId: String, messaging: @escaping @Sendable () async -> (any ShellMessaging)?) {
    self.clusterId = clusterId
    self.messaging = messaging
  }

  private var storage: JSONValue { .object(["type": "cluster", "clusterId": .string(clusterId)]) }

  private func readState(_ messaging: any ShellMessaging) async -> [String: JSONValue]? {
    guard let answer = try? await messaging.request(Self.readChannel, payload: storage),
      answer["callWasSuccessful"] == .bool(true), case .object(let state)? = answer["response"]
    else { return nil }
    return state
  }

  /// The entry of `key`: `nil` when main cannot read the file, `.some(nil)` when it has no entry.
  public func read(_ key: String) async -> JSONValue?? {
    await last?.value
    guard let messaging = await messaging(), let state = await readState(messaging) else { return nil }
    return .some(state[key])
  }

  /// Writes the entry of `key`; `nil` removes it.
  public func write(_ value: JSONValue?, for key: String) async {
    let previous = last
    let task = Task {
      await previous?.value
      await self.replace(value, for: key)
    }
    last = task
    await task.value
  }

  private func replace(_ value: JSONValue?, for key: String) async {
    // A file that cannot be read is not written over: its other entries would be lost.
    guard let messaging = await messaging(), var state = await readState(messaging), state[key] != value else { return }
    state[key] = value
    _ = try? await messaging.request(
      Self.writeChannel, payload: .object(["storage": storage, "state": .object(state)]))
  }
}

/// Where the state of the dock of one cluster is kept.
protocol DockPersistence: Sendable {
  /// `nil` when it cannot be read, `.some(nil)` when nothing was saved.
  func load() async -> JSONValue??
  /// `nil` removes the saved state.
  func save(_ state: JSONValue?) async
}

struct DockStoragePersistence: DockPersistence {
  static let key = "dock"
  let storage: DockStorage

  func load() async -> JSONValue?? { await storage.read(Self.key) }
  func save(_ state: JSONValue?) async { await storage.write(state, for: Self.key) }
}
