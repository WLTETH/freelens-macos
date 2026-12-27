/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import SwiftUI

/// An Electron accelerator, such as `Shift+CmdOrCtrl+P`, as a key and its modifiers.
///
/// The sidecar sends the accelerators of the Electron menu as they are. The native app runs on
/// macOS only, so `CmdOrCtrl` is Command.
public struct ElectronAccelerator: Hashable, Sendable {
  public var key: Character
  public var modifiers: Set<Modifier>

  public enum Modifier: Hashable, Sendable {
    case command, shift, option, control
  }

  /// The accelerator, or `nil` when it has no key or names one the native menu cannot show.
  public init?(_ text: String) {
    var modifiers = Set<Modifier>()
    var key: Character?
    // A key can be `+` itself, as in `CmdOrCtrl++`, so the text is split on the separators that
    // have a part on each side.
    var parts: [String] = []
    var current = ""
    for (index, character) in text.enumerated() {
      if character == "+", index > 0, !current.isEmpty {
        parts.append(current)
        current = ""
      } else {
        current.append(character)
      }
    }
    parts.append(current)

    for part in parts {
      switch part.lowercased() {
      case "cmdorctrl", "commandorcontrol", "cmd", "command", "super", "meta": modifiers.insert(.command)
      case "ctrl", "control": modifiers.insert(.control)
      case "alt", "option", "altgr": modifiers.insert(.option)
      case "shift": modifiers.insert(.shift)
      default:
        guard key == nil, let named = Self.character(forKey: part) else { return nil }
        key = named
      }
    }
    guard let key else { return nil }
    self.key = key
    self.modifiers = modifiers
  }

  private static func character(forKey name: String) -> Character? {
    if name.count == 1 { return Character(name.lowercased()) }
    if let named = namedKeys[name.lowercased()] { return named }
    if name.lowercased().hasPrefix("f"), let number = Int(name.dropFirst()), (1...12).contains(number),
      let scalar = Unicode.Scalar(0xF704 + number - 1)
    {
      return Character(scalar)
    }
    return nil
  }

  private static let namedKeys: [String: Character] = [
    "plus": "+", "numadd": "+", "numsub": "-", "numdec": ".", "num0": "0", "space": " ", "tab": "\t",
    "enter": "\r", "return": "\r", "escape": "\u{1B}", "esc": "\u{1B}", "backspace": "\u{7F}",
    "delete": "\u{F728}", "up": "\u{F700}", "down": "\u{F701}", "left": "\u{F702}", "right": "\u{F703}",
    "home": "\u{F729}", "end": "\u{F72B}", "pageup": "\u{F72C}", "pagedown": "\u{F72D}",
  ]

  public var keyEquivalent: KeyEquivalent { KeyEquivalent(key) }

  public var eventModifiers: EventModifiers {
    var result: EventModifiers = []
    if modifiers.contains(.command) { result.insert(.command) }
    if modifiers.contains(.shift) { result.insert(.shift) }
    if modifiers.contains(.option) { result.insert(.option) }
    if modifiers.contains(.control) { result.insert(.control) }
    return result
  }
}
