/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import SidecarClient

/// The local storage of a cluster frame: the file `lens-local-storage/<clusterId>.json` of the
/// Electron app, which main reads and writes through the request channels
/// `read-frame-local-storage` and `write-frame-local-storage`. Each feature keeps its data under its
/// own key. A write replaces the whole file, so all reads and writes of one cluster, from every
/// value of this type, happen one after another, and the other entries of the file stay as they are.
public struct FrameStorage: Sendable {
  private static let readChannel = "read-frame-local-storage"
  private static let writeChannel = "write-frame-local-storage"

  private let clusterId: String
  private let messaging: @Sendable () async -> (any ShellMessaging)?

  public init(clusterId: String, messaging: @escaping @Sendable () async -> (any ShellMessaging)?) {
    self.clusterId = clusterId
    self.messaging = messaging
  }

  private var storage: JSONValue { .object(["type": "cluster", "clusterId": .string(clusterId)]) }

  /// The whole state of the file, `nil` when main cannot read it.
  private func readState(_ messaging: any ShellMessaging) async -> [String: JSONValue]? {
    guard let answer = try? await messaging.request(Self.readChannel, payload: storage),
      answer["callWasSuccessful"] == .bool(true), case .object(let state)? = answer["response"]
    else { return nil }
    return state
  }

  /// The entry of `key`: `nil` when main cannot read the file, `.some(nil)` when it has no entry.
  public func read(_ key: String) async -> JSONValue?? {
    await FrameStorageQueue.shared.run(clusterId) {
      guard let messaging = await messaging(), let state = await readState(messaging) else { return JSONValue??.none }
      return .some(state[key])
    }
  }

  /// Writes the entry of `key`; `nil` removes it. False when main could not take it.
  @discardableResult
  public func write(_ value: JSONValue?, for key: String) async -> Bool {
    await FrameStorageQueue.shared.run(clusterId) {
      // A file that cannot be read is not written over: its other entries would be lost.
      guard let messaging = await messaging(), var state = await readState(messaging) else { return false }
      if state[key] == value { return true }
      state[key] = value
      let answer = try? await messaging.request(
        Self.writeChannel, payload: .object(["storage": storage, "state": .object(state)]))
      return answer?["callWasSuccessful"] == .bool(true)
    }
  }
}

/// Runs the operations on the file of each cluster in the order they arrive.
private actor FrameStorageQueue {
  static let shared = FrameStorageQueue()

  private var last: [String: Task<Void, Never>] = [:]

  func run<Value: Sendable>(_ clusterId: String, _ operation: @escaping @Sendable () async -> Value) async -> Value {
    let previous = last[clusterId]
    let task = Task {
      await previous?.value
      return await operation()
    }
    last[clusterId] = Task { _ = await task.value }
    return await task.value
  }
}
