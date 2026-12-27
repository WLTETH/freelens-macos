/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import SidecarClient

/// The colors of a variant of a theme that its preview shows.
public struct ThemePreviewColors: Equatable, Sendable {
  public var mainBackground: String
  public var sidebarBackground: String
  public var primary: String
  public var textColorPrimary: String
  public var contentColor: String
  public var textColorAccent: String
  public var textColorSecondary: String
  public var buttonPrimaryBackground: String

  static let keys = [
    "mainBackground", "sidebarBackground", "primary", "textColorPrimary", "contentColor", "textColorAccent",
    "textColorSecondary", "buttonPrimaryBackground",
  ]

  /// The colors of `json`, the `colors` of a variant, over those of `base`.
  init(json: JSONValue?, over base: ThemePreviewColors) {
    func color(_ key: String, _ fallback: String) -> String { json?[key]?.stringValue ?? fallback }
    mainBackground = color("mainBackground", base.mainBackground)
    sidebarBackground = color("sidebarBackground", base.sidebarBackground)
    primary = color("primary", base.primary)
    textColorPrimary = color("textColorPrimary", base.textColorPrimary)
    contentColor = color("contentColor", base.contentColor)
    textColorAccent = color("textColorAccent", base.textColorAccent)
    textColorSecondary = color("textColorSecondary", base.textColorSecondary)
    buttonPrimaryBackground = color("buttonPrimaryBackground", base.buttonPrimaryBackground)
  }

  init(
    mainBackground: String, sidebarBackground: String, primary: String, textColorPrimary: String,
    contentColor: String, textColorAccent: String, textColorSecondary: String, buttonPrimaryBackground: String
  ) {
    self.mainBackground = mainBackground
    self.sidebarBackground = sidebarBackground
    self.primary = primary
    self.textColorPrimary = textColorPrimary
    self.contentColor = contentColor
    self.textColorAccent = textColorAccent
    self.textColorSecondary = textColorSecondary
    self.buttonPrimaryBackground = buttonPrimaryBackground
  }
}

struct BuiltInThemeData {
  var name: String
  var displayName: String
  var description: String
  var author: String
  var dark: ThemePreviewColors?
  var light: ThemePreviewColors?
}

/// A theme the user can choose: a built-in one, or one of the themes directory.
public struct AvailableTheme: Equatable, Sendable, Identifiable {
  public var name: String
  public var displayName: String
  public var description: String
  public var author: String
  public var isBuiltIn: Bool
  /// The preview colors of each variant the theme has, dark first.
  public var variants: [(variant: TerminalThemeVariant, colors: ThemePreviewColors)]

  public var id: String { name }

  public static func == (lhs: AvailableTheme, rhs: AvailableTheme) -> Bool {
    lhs.name == rhs.name && lhs.displayName == rhs.displayName && lhs.description == rhs.description
      && lhs.author == rhs.author && lhs.isBuiltIn == rhs.isBuiltIn
      && lhs.variants.map(\.variant) == rhs.variants.map(\.variant)
      && lhs.variants.map(\.colors) == rhs.variants.map(\.colors)
  }

  /// The colors of `variant`, or of the other variant when the theme has only that one, as
  /// `getEffectiveVariant` picks it.
  public func colors(for variant: TerminalThemeVariant) -> ThemePreviewColors? {
    variants.first { $0.variant == variant }?.colors ?? variants.first?.colors
  }

  /// The text after the name: the description, and who made the theme.
  public var details: String {
    [description, author.isEmpty ? "" : "by \(author)"].filter { !$0.isEmpty }.joined(separator: ", ")
  }
}

/// A theme file of the themes directory that main could not apply.
public struct InvalidThemeFile: Equatable, Sendable, Identifiable {
  public var fileName: String
  public var error: String
  public var id: String { fileName }
}

/// The built-in themes and those of the themes directory, as `availableThemesInjectable` lists
/// them: the built-in ones first, then the imported ones by their name.
public struct ThemeCatalog: Equatable, Sendable {
  public private(set) var themes: [AvailableTheme]
  public private(set) var invalidFiles: [InvalidThemeFile]

  static let builtIn: [AvailableTheme] = builtInThemeData.map { data in
    AvailableTheme(
      name: data.name, displayName: data.displayName, description: data.description, author: data.author,
      isBuiltIn: true,
      variants: [(.dark, data.dark), (.light, data.light)].compactMap { variant, colors in
        colors.map { (variant, $0) }
      })
  }

  static var defaultTheme: AvailableTheme { builtIn[0] }

  public init() {
    themes = Self.builtIn
    invalidFiles = []
  }

  /// The catalog with the imported themes of `state`, an `ImportedThemesState` of main.
  public init(importedState state: JSONValue) {
    var imported: [AvailableTheme] = []
    if case .array(let entries)? = state["themes"] {
      for entry in entries {
        guard let file = entry["theme"], let name = file["metadata"]?["name"]?.stringValue, let spec = file["spec"]
        else { continue }
        let variants: [(TerminalThemeVariant, ThemePreviewColors)] = [TerminalThemeVariant.dark, .light].compactMap {
          variant in
          guard let colors = spec[variant.rawValue], colors != .null,
            let base = Self.defaultTheme.colors(for: variant)
          else { return nil }
          return (variant, ThemePreviewColors(json: colors["colors"], over: base))
        }
        imported.append(
          AvailableTheme(
            name: name, displayName: spec["displayName"]?.stringValue ?? name,
            description: spec["description"]?.stringValue ?? "", author: spec["author"]?.stringValue ?? "",
            isBuiltIn: false, variants: variants))
      }
    }
    imported.sort { $0.displayName.localizedStandardCompare($1.displayName) == .orderedAscending }
    themes = Self.builtIn + imported
    var invalid: [InvalidThemeFile] = []
    if case .array(let files)? = state["invalidFiles"] {
      for file in files {
        if let fileName = file["fileName"]?.stringValue {
          invalid.append(InvalidThemeFile(fileName: fileName, error: file["error"]?.stringValue ?? ""))
        }
      }
    }
    invalidFiles = invalid
  }

  /// The theme of `name`, or the default theme when no theme has it, as `findTheme` does.
  public func theme(named name: String) -> AvailableTheme {
    themes.first { $0.name == name } ?? Self.defaultTheme
  }

  /// The choices of the terminal theme: one per variant of each theme, with the value
  /// `<name>:<variant>` (`terminal-theme.tsx`).
  public var terminalThemeOptions: [(value: String, label: String)] {
    themes.flatMap { theme in
      theme.variants.map { variant, _ in
        (
          "\(theme.name):\(variant.rawValue)",
          theme.variants.count > 1
            ? "\(theme.displayName) (\(variant == .dark ? "Dark" : "Light"))" : theme.displayName
        )
      }
    }
  }

  /// The option of the terminal theme that is selected, `""` for Match Freelens Theme. A theme
  /// with a single variant is listed once, under the variant it has.
  public func selectedTerminalTheme(name: String, variant: TerminalThemeVariant) -> String {
    guard !name.isEmpty else { return "" }
    let options = terminalThemeOptions.map(\.value)
    let value = "\(name):\(variant.rawValue)"
    return options.first { $0 == value } ?? options.first { $0.hasPrefix("\(name):") } ?? ""
  }
}

/// The accent colors the preferences offer (`renderer/themes/accent-colors.ts`).
public enum AccentColors {
  public static let options: [(value: String, label: String)] = [
    ("#00a7a0", "Teal"),
    ("#00bcd4", "Cyan"),
    ("#29b6f6", "Sky"),
    ("#2196f3", "Blue"),
    ("#5c6bc0", "Indigo"),
    ("#7c4dff", "Violet"),
    ("#9c27b0", "Purple"),
    ("#b39ddb", "Lavender"),
    ("#d81b60", "Pink"),
    ("#f06292", "Rose"),
  ]

  /// Whether `color` is a custom color: one that is set and is not an option.
  public static func isCustom(_ color: String?) -> Bool {
    guard let color, !color.isEmpty else { return false }
    return !options.contains { $0.value == color }
  }
}
