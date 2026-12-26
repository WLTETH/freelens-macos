/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import AppKit
import SwiftTerm
import SwiftUI

/// What the keys of a macOS terminal send that SwiftTerm does not (`terminal-key-mapping.ts`), and
/// the keys of `keyHandler`.
enum TerminalKey: Equatable {
  case send(String)
  case clear
  /// Ctrl+C with a selection sends nothing.
  case ignore

  static func match(keyCode: UInt16, flags: NSEvent.ModifierFlags, hasSelection: Bool) -> TerminalKey? {
    let modifiers = flags.intersection([.shift, .control, .option, .command])
    switch (modifiers, keyCode) {
    case (.option, 123): return .send("\u{1b}b")  // backward-word
    case (.option, 124): return .send("\u{1b}f")  // forward-word
    case (.option, 117): return .send("\u{1b}d")  // kill-word
    case (.command, 123): return .send("\u{01}")  // beginning-of-line
    case (.command, 124): return .send("\u{05}")  // end-of-line
    case (.command, 51): return .send("\u{15}")  // backward-kill-line
    case (.command, 117): return .send("\u{0b}")  // kill-line
    default: break
    }
    if flags.contains(.command), keyCode == 40 { return .clear }
    if flags.contains(.control), keyCode == 8, hasSelection { return .ignore }
    return nil
  }
}

/// SwiftTerm's view with the behaviour of the xterm of the Electron app.
final class FreelensTerminalView: TerminalView, DockKeyClaiming {
  var copyOnSelect = false
  /// The pasteboard of copy on select and of the right click.
  var pasteboard = NSPasteboard.general

  /// Ctrl+W and Escape belong to the shell, not to the dock.
  func claims(keyCode: UInt16, flags: NSEvent.ModifierFlags) -> Bool {
    keyCode == 53 || (keyCode == 13 && flags.contains(.control) && !flags.contains(.command))
  }

  override func selectionChanged(source: Terminal) {
    super.selectionChanged(source: source)
    guard copyOnSelect, let text = getSelection()?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty
    else { return }
    pasteboard.clearContents()
    pasteboard.setString(text, forType: .string)
  }

  /// A right click pastes when copy on select is on; there is no menu, as in Electron.
  override func menu(for event: NSEvent) -> NSMenu? {
    if copyOnSelect, pasteboard.string(forType: .string)?.isEmpty == false { paste(self) }
    return nil
  }

  /// `xterm.clear()`: keeps only the line of the cursor, at the top, and drops the scrollback.
  func clearScreen() {
    let row = terminal.getCursorLocation().y
    if row > 0 { feed(text: "\u{1b}[\(row)S\u{1b}[\(row)A") }
    feed(text: "\u{1b}7\u{1b}[E\u{1b}[J\u{1b}8")
    clearScrollback()
  }
}
