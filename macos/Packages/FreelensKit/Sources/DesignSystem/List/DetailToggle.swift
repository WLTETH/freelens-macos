/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

/// Decides which row the detail panel shows, as a click on a row toggles the details in the
/// Electron app: a click on a row opens its details, and a click on the row whose details are open
/// closes them.
///
/// The table reports a click in two steps. When the mouse goes down on a row that is not selected,
/// the selection changes; when the mouse comes up, the row reports the click. A click on the row
/// that is already selected reports only the second step. `pendingClick` keeps the first step, so
/// that the second step of the same click does not close the details it just opened.
public struct DetailToggle<ID: Hashable>: Equatable {
  public private(set) var detail: ID?
  private(set) var pendingClick: ID?

  public init(detail: ID? = nil) {
    self.detail = detail
  }

  /// The selection changed. One selected row shows its details. `isMouseDown` tells a click,
  /// which reports itself again with `rowClicked`, from a move with the keyboard, which does not.
  public mutating func selectionChanged(to selection: Set<ID>, isMouseDown: Bool) {
    guard selection.count == 1, let id = selection.first else {
      pendingClick = nil
      return
    }
    detail = id
    pendingClick = isMouseDown ? id : nil
  }

  /// The mouse came up on a row. A Command-click or Shift-click only changes the selection.
  public mutating func rowClicked(_ id: ID, extendsSelection: Bool = false) {
    if extendsSelection {
      pendingClick = nil
      return
    }
    if pendingClick == id {
      pendingClick = nil
      return
    }
    pendingClick = nil
    detail = detail == id ? nil : id
  }

  /// Something else set the row of the panel, such as Close, Escape or a double-click.
  public mutating func setDetail(_ id: ID?) {
    detail = id
    pendingClick = nil
  }

  /// The selection to keep when the panel closes. A single selected row is cleared, so that a click
  /// on it opens its details again.
  public static func selectionAfterClosing(_ selection: Set<ID>) -> Set<ID> {
    selection.count == 1 ? [] : selection
  }
}
