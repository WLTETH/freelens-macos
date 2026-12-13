/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation

/// Tells whether the width of the sidebar column may be saved for a scope.
///
/// The column has the width of the sidebar of the previous scope until the window has put in the
/// saved width of the new one. A width read in between would be saved for the wrong scope, which
/// gave the sidebar of a cluster the width of the cluster the user came from. The restore
/// is therefore tracked per scope: a width is saved only for the scope whose restore has finished.
struct SidebarWidthRestore: Equatable {
  private(set) var restoredScope: String?

  func mayRecord(for scope: String) -> Bool {
    restoredScope == scope
  }

  /// The sidebar of `scope` appeared and the restore of its width starts.
  mutating func begin(scope: String) {
    restoredScope = nil
  }

  /// The saved width of `scope` is in place. Ignored when the window already shows another
  /// scope, whose own restore decides.
  mutating func finish(scope: String, current: String) {
    guard scope == current else { return }
    restoredScope = scope
  }

  /// The sidebar of `scope` went away. The sidebar of a later scope may have appeared before this
  /// is reported, so only the scope that is restored ends.
  mutating func end(scope: String) {
    guard restoredScope == scope else { return }
    restoredScope = nil
  }

  /// The window shows another scope.
  mutating func switchScope(to scope: String) {
    guard restoredScope != scope else { return }
    restoredScope = nil
  }
}
