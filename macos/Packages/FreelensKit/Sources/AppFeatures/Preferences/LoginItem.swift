/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation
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

/// Whether the app starts without its main window, as the Electron app does when it starts on
/// login: macOS marks the open-application event of a login item, and `--hidden` asks for it too.
public enum StartHidden {
  public static func applies(launchEvent: NSAppleEventDescriptor?, arguments: [String]) -> Bool {
    arguments.contains("--hidden") || wasLaunchedAsLoginItem(launchEvent)
  }

  static func wasLaunchedAsLoginItem(_ event: NSAppleEventDescriptor?) -> Bool {
    guard let event, event.eventID == AEEventID(kAEOpenApplication) else { return false }
    return event.paramDescriptor(forKeyword: AEKeyword(keyAEPropData))?.enumCodeValue
      == OSType(keyAELaunchedAsLogInItem)
  }
}
