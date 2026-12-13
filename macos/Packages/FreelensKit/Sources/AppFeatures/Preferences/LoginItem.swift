/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import ServiceManagement
import os

/// Starts the app on login, or stops doing so, for the "Automatically start Freelens on login"
/// preference. The Electron app sets the login item of its own binary; the headless sidecar
/// leaves this to the native app.
public enum LoginItem {
  private static let logger = Logger(subsystem: "app.freelens", category: "Preferences")

  @MainActor
  public static func set(_ enabled: Bool) {
    let service = SMAppService.mainApp
    do {
      if enabled, service.status != .enabled {
        try service.register()
      } else if !enabled, service.status == .enabled {
        try service.unregister()
      }
    } catch {
      logger.error("Could not change the login item: \(String(describing: error), privacy: .public)")
    }
  }
}
