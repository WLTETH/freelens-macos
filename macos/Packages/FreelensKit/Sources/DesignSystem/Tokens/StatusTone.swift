/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import AppKit
import SwiftUI

/// The status colors of the Freelens theme (`colorOk`, `colorSuccess`, `colorInfo`,
/// `colorWarning`, `colorError`, `colorSoftError`, `colorVague`, `colorTerminated`).
///
/// Each tone has two colors:
/// - `fill` for shapes that carry the status (status bricks, icons). Light and dark take the
///   values of the "Freelens" theme; Increase Contrast takes those of the "High Contrast" theme.
/// - `text` for colored text on a neutral background. It takes the "High Contrast" theme values
///   in every mode, because the "Freelens" values fall below WCAG AA as text.
public enum StatusTone: String, CaseIterable, Sendable {
  case ok
  case success
  case info
  case warning
  case error
  case softError
  case vague
  case terminated

  struct Palette {
    let light: UInt32
    let dark: UInt32
    let highContrastLight: UInt32
    let highContrastDark: UInt32
  }

  var fillPalette: Palette {
    switch self {
    case .ok: Palette(light: 0x399C3D, dark: 0x4CAF50, highContrastLight: 0x005917, highContrastDark: 0x6BF27E)
    case .success: Palette(light: 0x206923, dark: 0x43A047, highContrastLight: 0x005917, highContrastDark: 0x6BF27E)
    case .info: Palette(light: 0x2D71A4, dark: 0x00A7A0, highContrastLight: 0x004D8C, highContrastDark: 0x8AB4FF)
    case .warning: Palette(light: 0xFF9800, dark: 0xFF9800, highContrastLight: 0x604800, highContrastDark: 0xFFE14A)
    case .error: Palette(light: 0xCE3933, dark: 0xCE3933, highContrastLight: 0x9D0000, highContrastDark: 0xFF8A8A)
    case .softError:
      Palette(light: 0xE85555, dark: 0xE85555, highContrastLight: 0x833300, highContrastDark: 0xFFA260)
    case .vague: Palette(light: 0xEDEDED, dark: 0x36393E, highContrastLight: 0xA6A6A6, highContrastDark: 0x3D3D3D)
    case .terminated:
      Palette(light: 0x9DABB5, dark: 0x4C5053, highContrastLight: 0x474747, highContrastDark: 0xB3B3B3)
    }
  }

  var textPalette: Palette {
    let contrast = fillPalette
    return Palette(
      light: contrast.highContrastLight, dark: contrast.highContrastDark,
      highContrastLight: contrast.highContrastLight, highContrastDark: contrast.highContrastDark)
  }

  /// The color for shapes that show this status.
  public var fill: Color { Color(nsColor: fillPalette.dynamicColor(name: "StatusFill.\(rawValue)")) }

  /// The color for text that shows this status on a neutral background.
  public var text: Color { Color(nsColor: textPalette.dynamicColor(name: "StatusText.\(rawValue)")) }
}

extension StatusTone.Palette {
  func value(for appearance: NSAppearance) -> UInt32 {
    value(
      for: appearance.bestMatch(from: [
        .aqua, .darkAqua, .accessibilityHighContrastAqua, .accessibilityHighContrastDarkAqua,
      ]))
  }

  /// The value for an appearance name that `bestMatch` returned. Increase Contrast makes the
  /// system match the high-contrast names.
  func value(for match: NSAppearance.Name?) -> UInt32 {
    switch match {
    case .darkAqua: return dark
    case .accessibilityHighContrastAqua: return highContrastLight
    case .accessibilityHighContrastDarkAqua: return highContrastDark
    default: return light
    }
  }

  func dynamicColor(name: String) -> NSColor {
    NSColor(name: NSColor.Name(name)) { appearance in
      NSColor(rgb: value(for: appearance))
    }
  }
}

extension NSColor {
  convenience init(rgb: UInt32) {
    self.init(
      srgbRed: CGFloat((rgb >> 16) & 0xFF) / 255,
      green: CGFloat((rgb >> 8) & 0xFF) / 255,
      blue: CGFloat(rgb & 0xFF) / 255,
      alpha: 1)
  }
}
