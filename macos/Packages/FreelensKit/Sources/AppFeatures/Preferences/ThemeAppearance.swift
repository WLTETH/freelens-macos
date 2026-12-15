/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import AppKit

/// Applies the theme variant of the preferences to the whole app. `NSApp.appearance` reaches every
/// window, sheet, alert and menu; `System` clears it, so that the windows follow macOS.
///
/// The last variant is kept in the defaults of the app, so that the next launch has it before the
/// sidecar answers. The preferences of the sidecar stay the source of truth and replace it.
public enum ThemeAppearance {
  static let defaultsKey = "themeVariant"

  /// The appearance of a variant, `nil` for the one that follows macOS.
  public static func appearance(for variant: ThemeVariant) -> NSAppearance? {
    switch variant {
    case .system: nil
    case .dark: NSAppearance(named: .darkAqua)
    case .light: NSAppearance(named: .aqua)
    }
  }

  /// Applies `variant` to the app.
  @MainActor public static func apply(_ variant: ThemeVariant, to application: NSApplication = .shared) {
    application.appearance = appearance(for: variant)
  }

  /// The variant of the last run, or `System` when there is none.
  public static func stored(in defaults: UserDefaults = .standard) -> ThemeVariant {
    defaults.string(forKey: defaultsKey).flatMap(ThemeVariant.init(rawValue:)) ?? .system
  }

  public static func store(_ variant: ThemeVariant, in defaults: UserDefaults = .standard) {
    defaults.set(variant.rawValue, forKey: defaultsKey)
  }
}
