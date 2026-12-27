/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import AppKit
import CoreText
import SidecarClient
import SwiftTerm

/// The colors, the font and the options of the terminal from the preferences and the themes.
struct TerminalAppearance: Equatable {
  /// `terminalColors` of the theme, by token.
  var colors: [String: String]
  var fontFamily: String
  var fontSize: Double
  var copyOnSelect: Bool

  static let ansiTokens = [
    "black", "red", "green", "yellow", "blue", "magenta", "cyan", "white", "brightBlack", "brightRed",
    "brightGreen", "brightYellow", "brightBlue", "brightMagenta", "brightCyan", "brightWhite",
  ]

  init(preferences: UserPreferences, imported: JSONValue?, isDark: Bool) {
    // An empty terminal theme matches the theme of the app.
    let matches = preferences.terminalTheme.isEmpty
    colors = Self.colors(
      theme: matches ? preferences.theme : preferences.terminalTheme,
      variant: matches ? (isDark ? "dark" : "light") : preferences.terminalThemeVariant.rawValue,
      imported: imported)
    fontFamily = preferences.terminalConfig.fontFamily
    fontSize = preferences.terminalConfig.fontSize
    copyOnSelect = preferences.terminalCopyOnSelect
  }

  /// `resolveThemeVariant`: the tokens of the default theme under those of the theme. A theme without
  /// the variant gives its only one; a theme that is gone gives the default theme.
  static func colors(theme name: String, variant: String, imported: JSONValue?) -> [String: String] {
    var spec = builtInTerminalColors[name]
    if spec == nil, case .array(let entries)? = imported?["themes"] {
      for entry in entries where entry["theme"]?["metadata"]?["name"]?.stringValue == name {
        var variants: [String: [String: String]] = [:]
        for key in ["dark", "light"] {
          guard case .object(let content)? = entry["theme"]?["spec"]?[key] else { continue }
          var colors: [String: String] = [:]
          if case .object(let tokens)? = content["terminalColors"] {
            colors = tokens.compactMapValues(\.stringValue)
          }
          variants[key] = colors
        }
        spec = variants
      }
    }
    let theme = spec ?? builtInTerminalColors[PreferenceDefaults.theme] ?? [:]
    let effective = theme[variant] != nil ? variant : (variant == "dark" ? "light" : "dark")
    let base = builtInTerminalColors[PreferenceDefaults.theme]?[effective] ?? [:]
    return base.merging(theme[effective] ?? [:]) { $1 }
  }

  func color(_ token: String) -> NSColor? {
    guard let value = colors[token], let (red, green, blue, alpha) = HexColor.components(value) else { return nil }
    return NSColor(srgbRed: red, green: green, blue: blue, alpha: alpha)
  }

  var ansiColors: [SwiftTerm.Color] {
    Self.ansiTokens.map { token in
      let (red, green, blue, _) = colors[token].flatMap(HexColor.components) ?? (0, 0, 0, 1)
      return SwiftTerm.Color(red8: UInt16(red * 255), green8: UInt16(green * 255), blue8: UInt16(blue * 255))
    }
  }
}

/// The fonts of the terminal. The Electron app bundles them, and the sidecar carries them.
@MainActor
enum TerminalFontLoader {
  /// The file of a font of the preferences, by its name and alias (`features/terminal/renderer/fonts`).
  static let files: [String: String] = [
    "AnonymicePro": "AnonymiceProNerdFont", "BlexMono": "BlexMonoNerdFont", "FiraCode": "FiraCodeNerdFont",
    "JetBrainsMono": "JetBrainsMonoNerdFont", "Red Hat Mono": "RedHatMono", "RobotoMono": "RobotoMonoNerdFont",
    "SauceCodePro": "SauceCodeProNerdFont", "SpaceMono": "SpaceMonoNerdFont",
  ]

  private static var descriptors: [String: CTFontDescriptor] = [:]

  static var assetsDirectory: URL? {
    Bundle.main.resourceURL?.appending(
      path: "sidecar/Freelens Sidecar.app/Contents/Resources/app/static/build/assets")
  }

  static func fileName(for family: String) -> String? {
    if let file = files[family] { return file }
    let name = TerminalFonts.all.first { $0.alias == family }?.name
    return name.flatMap { files[$0] }
  }

  /// The bundled font of `family`, else an installed one, else the system's monospaced font.
  static func font(family: String, size: Double) -> NSFont {
    if let file = fileName(for: family), let descriptor = descriptor(file) {
      return CTFontCreateWithFontDescriptor(descriptor, size, nil) as NSFont
    }
    return NSFontManager.shared.font(withFamily: family, traits: [], weight: 5, size: size)
      ?? NSFont(name: family, size: size) ?? .monospacedSystemFont(ofSize: size, weight: .regular)
  }

  private static func descriptor(_ file: String) -> CTFontDescriptor? {
    if let descriptor = descriptors[file] { return descriptor }
    // The build adds a hash to the name of an asset.
    guard let directory = assetsDirectory,
      let url = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil))?
        .first(where: { $0.pathExtension == "ttf" && $0.lastPathComponent.hasPrefix("\(file)-") }),
      let found = (CTFontManagerCreateFontDescriptorsFromURL(url as CFURL) as? [CTFontDescriptor])?.first
    else { return nil }
    descriptors[file] = found
    return found
  }
}
