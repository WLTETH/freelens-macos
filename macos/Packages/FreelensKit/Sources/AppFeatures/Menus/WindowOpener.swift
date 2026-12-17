/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import AppKit
import SwiftUI

/// Shows the main window: it brings the app forward, and opens the window when none is open, as
/// `showApplicationWindow` of the Electron app does before it navigates. The sidecar has no window
/// of its own. A view registers `open` because only a view has `openWindow`.
@MainActor
public final class WindowOpener {
  /// Opens the main window. Set by `registersWindowOpener`.
  public var open: (@MainActor () -> Void)?
  private let hasWindow: @MainActor () -> Bool
  private let activate: @MainActor () -> Void

  public init(
    hasWindow: @escaping @MainActor () -> Bool = { NSApp.windows.contains { $0.canBecomeMain } },
    activate: @escaping @MainActor () -> Void = { NSApp.activate() }
  ) {
    self.hasWindow = hasWindow
    self.activate = activate
  }

  public func show() {
    if !hasWindow() {
      open?()
    }
    activate()
  }
}

extension View {
  /// Gives the opener the way to open the window with the `id`.
  public func registersWindowOpener(_ opener: WindowOpener, windowID: String) -> some View {
    modifier(WindowOpenerRegistration(opener: opener, windowID: windowID))
  }
}

private struct WindowOpenerRegistration: ViewModifier {
  let opener: WindowOpener
  let windowID: String
  @Environment(\.openWindow) private var openWindow

  func body(content: Content) -> some View {
    content.onAppear { opener.open = { openWindow(id: windowID) } }
  }
}
