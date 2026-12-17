/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

extension ShellModel {
  /// Whether the app quits when its last window closes. As in Electron
  /// (`setup-behaviour-on-close-of-last-window`), the app keeps running while the menu bar extra
  /// shows, so that the extra can open a window again, and quits when the user turned it off.
  public var quitsWhenLastWindowCloses: Bool { !showTrayIcon }
}
