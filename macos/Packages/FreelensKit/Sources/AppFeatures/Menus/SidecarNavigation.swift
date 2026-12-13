/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation
import SidecarClient
import os

/// Opens the pages that the sidecar navigates to. The sidecar has no window, so it sends the
/// path of each navigation, such as the one of a menu item, the tray or an extension, on the
/// `navigate` channel.
@MainActor
public final class SidecarNavigation {
  private let navigator: Navigator
  private var task: Task<Void, Never>?
  private let logger = Logger(subsystem: "app.freelens", category: "Menus")

  public init(navigator: Navigator) {
    self.navigator = navigator
  }

  /// The path of a `navigate` event, or `nil` when the event has none.
  static func path(of payload: JSONValue) -> String? {
    payload["url"]?.stringValue
  }

  public func connect(to messaging: any ShellMessaging) {
    disconnect()
    task = Task { [navigator, logger] in
      do {
        for try await payload in try await messaging.messages(on: "navigate") {
          if let path = Self.path(of: payload) {
            navigator.navigate(toPath: path)
          }
        }
      } catch {
        logger.error("The navigate channel stopped: \(String(describing: error), privacy: .public)")
      }
    }
  }

  public func disconnect() {
    task?.cancel()
    task = nil
  }
}
