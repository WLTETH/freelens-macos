/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

/// The kinds of tab of the dock. A feature adds one line here. The first one that matches a tab
/// shows it, so a kind that takes only some tabs of a `kind` comes before the one that takes all.
/// See `README.md` in this folder.
@MainActor
enum DockTabKinds {
  static var all: [DockTabKind] {
    [
      NodeDrainDockTab.kind(),
      TerminalDockTab.tabKind(),
      LogsDockTab.tabKind(),
    ] + EditorTabs.kinds()
  }
}
