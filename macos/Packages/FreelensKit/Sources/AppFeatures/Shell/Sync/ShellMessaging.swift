/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import SidecarClient

/// The part of the control channel the shell uses. `ControlChannel` conforms; tests use a fake.
public protocol ShellMessaging: Sendable {
  func request(_ channel: String, payload: JSONValue) async throws -> JSONValue
  func send(message channel: String, payload: JSONValue) async throws
  /// The messages on `channel` from now on.
  func messages(on channel: String) async throws -> AsyncThrowingStream<JSONValue, Error>
}

extension ControlChannel: ShellMessaging {
  public func messages(on channel: String) async throws -> AsyncThrowingStream<JSONValue, Error> {
    let subscription = try await subscribe(channel)
    return AsyncThrowingStream { continuation in
      let task = Task {
        do {
          for try await value in subscription {
            continuation.yield(value)
          }
          continuation.finish()
        } catch {
          continuation.finish(throwing: error)
        }
      }
      continuation.onTermination = { _ in task.cancel() }
    }
  }
}

/// The names of the existing channels of the Electron main process that the shell uses.
public enum ShellChannels {
  /// All catalog entities of main, as one list in the order of main, at once and on each change.
  /// The channel of the native bridge, not `catalog:items`: that IPC message reaches a subscription
  /// as its argument list, `[items]`.
  public static let catalogEntities = "catalog-entities"
  /// The state of a core store by its `configName` (`corePersistentStorageStateChannel`).
  public static let coreStoreState = "core-persistent-storage-state"

  /// The channel on which main sends the changes of a core store.
  public static func coreStoreFromMain(_ configName: String) -> String {
    "store-sync-renderer:core:\(configName)"
  }

  /// The channel on which a frame sends its changes of a core store to main.
  public static func coreStoreToMain(_ configName: String) -> String {
    "store-sync-main:core:\(configName)"
  }
}
