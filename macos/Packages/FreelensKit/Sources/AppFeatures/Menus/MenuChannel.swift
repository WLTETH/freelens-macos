/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation
import SidecarClient
import os

/// The two channels of a menu of the sidecar: the items it sends, and the click that asks it to
/// run the action of an item.
@MainActor
final class MenuChannel {
  private let itemsChannel: String
  private let clickChannel: String
  private var messaging: (any ShellMessaging)?
  private var task: Task<Void, Never>?
  private let logger = Logger(subsystem: "app.freelens", category: "Menus")

  init(items: String, click: String) {
    itemsChannel = items
    clickChannel = click
  }

  /// Passes each list of items of the sidecar to `apply`, until `disconnect` or the end of the
  /// connection.
  func connect(to messaging: any ShellMessaging, apply: @escaping @MainActor (JSONValue) -> Void) {
    disconnect()
    self.messaging = messaging
    let channel = itemsChannel
    task = Task { [logger] in
      do {
        for try await payload in try await messaging.messages(on: channel) {
          apply(payload)
        }
      } catch {
        logger.error("The \(channel, privacy: .public) channel stopped: \(String(describing: error), privacy: .public)")
      }
    }
  }

  func disconnect() {
    task?.cancel()
    task = nil
    messaging = nil
  }

  /// Asks the sidecar to run the action of the item.
  func click(_ id: String) {
    guard let messaging else { return }
    let channel = clickChannel
    Task { [logger] in
      do {
        _ = try await messaging.request(channel, payload: ["id": .string(id)])
      } catch {
        logger.error("Could not run \(id, privacy: .public): \(String(describing: error), privacy: .public)")
      }
    }
  }
}
