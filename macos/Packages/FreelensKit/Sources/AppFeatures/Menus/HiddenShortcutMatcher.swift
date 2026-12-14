/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import AppKit

/// Finds the hidden menu item that a key press runs.
enum HiddenShortcutMatcher {
  /// The id of the item whose accelerator is the key with the modifiers, or `nil`. `key` is the
  /// character of the key without modifiers, as `NSEvent.charactersIgnoringModifiers` has it.
  static func match(
    key: String, flags: NSEvent.ModifierFlags, in shortcuts: [(id: String, shortcut: ElectronAccelerator)]
  ) -> String? {
    guard key.count == 1 else { return nil }
    let pressed = modifiers(of: flags)
    return shortcuts.first { entry in
      String(entry.shortcut.key) == key.lowercased() && entry.shortcut.modifiers == pressed
    }?.id
  }

  static func modifiers(of flags: NSEvent.ModifierFlags) -> Set<ElectronAccelerator.Modifier> {
    var result = Set<ElectronAccelerator.Modifier>()
    if flags.contains(.command) { result.insert(.command) }
    if flags.contains(.shift) { result.insert(.shift) }
    if flags.contains(.option) { result.insert(.option) }
    if flags.contains(.control) { result.insert(.control) }
    return result
  }
}
