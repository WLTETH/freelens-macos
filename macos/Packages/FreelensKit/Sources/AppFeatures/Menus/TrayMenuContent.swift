/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import AppKit
import SwiftUI

/// The menu bar extra: the tray menu of the Electron app, with the items that features and
/// extensions add to it.
public struct FreelensMenuBarExtra: Scene {
  let model: TrayMenuModel
  let windowID: String
  @Binding var isInserted: Bool

  /// `windowID` is the `id` of the main window, which Open Freelens opens when it is closed.
  public init(model: TrayMenuModel, windowID: String, isInserted: Binding<Bool>) {
    self.model = model
    self.windowID = windowID
    _isInserted = isInserted
  }

  public var body: some Scene {
    MenuBarExtra(isInserted: $isInserted) {
      TrayMenuContent(model: model, windowID: windowID)
    } label: {
      // The Lens logo of the tray icon of the Electron app, as a template image: the menu bar
      // colors it for light, dark and a tinted menu bar.
      Image("TrayIcon").renderingMode(.template).resizable().scaledToFit().frame(width: 16, height: 16)
    }
  }
}

/// The items of the tray menu.
struct TrayMenuContent: View {
  /// The tray item that opens the application window.
  static let openAppID = "open-app"

  let model: TrayMenuModel
  let windowID: String
  @Environment(\.openWindow) private var openWindow

  var body: some View {
    TrayItemsView(model: model, parentId: nil) { id in
      if id == Self.openAppID {
        openApplication()
      } else {
        model.click(id)
      }
    }
  }

  /// Brings the app forward, and opens its window when none is open. The sidecar has no window.
  private func openApplication() {
    if !NSApp.windows.contains(where: { $0.canBecomeMain }) {
      openWindow(id: windowID)
    }
    NSApp.activate()
  }
}

struct TrayItemsView: View {
  let model: TrayMenuModel
  let parentId: String?
  let click: (String) -> Void

  var body: some View {
    ForEach(model.children(of: parentId)) { item in
      if item.isSeparator {
        Divider()
      } else if model.hasChildren(item.id) {
        Menu(item.label ?? item.id) {
          TrayItemsView(model: model, parentId: item.id, click: click)
        }
        .disabled(!item.isEnabled)
      } else {
        Button(item.label ?? item.id) { click(item.id) }
          .disabled(!item.isEnabled)
          .help(item.tooltip ?? "")
      }
    }
  }
}
