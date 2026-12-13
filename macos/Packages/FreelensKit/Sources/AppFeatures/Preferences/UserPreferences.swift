/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation
import SidecarClient

/// The preferences of `lens-user-store`, as the renderer of the Electron app reads them.
///
/// Main keeps the preferences in the form `toStore` gives them
/// (`packages/core/src/features/user-preferences/common/preference-descriptors.injectable.ts`):
/// a default is left out. `init(stored:)` applies `fromStore` to each of them, and the
/// `PreferenceWrite` functions apply `toStore`, so that the app writes the same file as Electron.
public struct UserPreferences: Equatable, Sendable {
  public var httpsProxy: String?
  public var shell: String?
  public var theme: String
  public var themeVariant: ThemeVariant
  public var accentColorDark: String?
  public var accentColorLight: String?
  public var overviewStyle: OverviewStyle
  public var zoom: Int
  public var terminalTheme: String
  public var terminalThemeVariant: TerminalThemeVariant
  public var localeTimezone: String
  public var allowUntrustedCAs: Bool
  public var downloadMirror: String
  public var downloadCustomMirror: String
  public var downloadKubectlBinaries: Bool
  public var downloadBinariesPath: String?
  public var kubectlBinariesPath: String?
  public var helmBinariesPath: String?
  public var helmServerSide: Bool
  public var openAtLogin: Bool
  public var showTrayIcon: Bool
  public var hotbarAutoHide: Bool
  public var maxCombinedLogsPods: Int
  public var terminalCopyOnSelect: Bool
  /// The synced files and folders, in their order, with what else the store keeps for each.
  public var syncKubeconfigEntries: [KubeconfigSyncEntry]
  public var editorConfiguration: EditorConfiguration
  public var terminalConfig: TerminalConfiguration
  /// The custom registry, or `nil` for the default one.
  public var extensionRegistryCustomUrl: String?
  public var marketplaceIndexUrl: String?

  /// The preferences of `stored`, the `preferences` object of the store, with the defaults of
  /// this machine.
  public init(stored: [String: JSONValue], defaults: PreferenceDefaults) {
    let stored = Self.migratingLegacyThemes(stored)
    func string(_ key: String) -> String? { stored[key]?.stringValue }
    func nonEmpty(_ key: String) -> String? { string(key).flatMap { $0.isEmpty ? nil : $0 } }
    func bool(_ key: String, default value: Bool) -> Bool {
      if case .bool(let stored)? = stored[key] { return stored }
      return value
    }

    httpsProxy = string("httpsProxy")
    shell = string("shell")
    theme = nonEmpty("theme") ?? PreferenceDefaults.theme
    themeVariant = string("themeVariant") == "dark" ? .dark : string("themeVariant") == "light" ? .light : .system
    accentColorDark = string("accentColorDark")
    accentColorLight = string("accentColorLight")
    overviewStyle = string("overviewStyle") == "cards" ? .cards : .charts
    zoom = stored["zoom"]?.intValue.flatMap { ZoomSteps.all.contains($0) ? $0 : nil } ?? ZoomSteps.default
    terminalTheme = string("terminalTheme") ?? ""
    terminalThemeVariant = string("terminalThemeVariant") == "light" ? .light : .dark
    localeTimezone = nonEmpty("localeTimezone") ?? defaults.timezone
    allowUntrustedCAs = bool("allowUntrustedCAs", default: false)
    downloadMirror = nonEmpty("downloadMirror").flatMap { DownloadMirror.ids.contains($0) ? $0 : nil } ?? DownloadMirror.defaultId
    downloadCustomMirror = string("downloadCustomMirror") ?? ""
    downloadKubectlBinaries = bool("downloadKubectlBinaries", default: true)
    downloadBinariesPath = string("downloadBinariesPath")
    kubectlBinariesPath = string("kubectlBinariesPath")
    helmBinariesPath = string("helmBinariesPath")
    helmServerSide = bool("helmServerSide", default: true)
    openAtLogin = bool("openAtLogin", default: false)
    showTrayIcon = bool("showTrayIcon", default: true)
    hotbarAutoHide = bool("hotbarAutoHide", default: false)
    maxCombinedLogsPods = CombinedLogsPods.clamp(stored["logViewerPreferences"]?["maxCombinedLogsPods"])
    terminalCopyOnSelect = bool("terminalCopyOnSelect", default: false)
    if case .array(let entries)? = stored["syncKubeconfigEntries"] {
      syncKubeconfigEntries = entries.compactMap(KubeconfigSyncEntry.init(json:))
    } else {
      syncKubeconfigEntries = defaults.kubeconfigSyncPaths.map { KubeconfigSyncEntry(filePath: $0) }
    }
    editorConfiguration = EditorConfiguration(stored: stored["editorConfiguration"])
    terminalConfig = TerminalConfiguration(stored: stored["terminalConfig"])
    if case .object(let registry)? = stored["extensionRegistryUrl"], registry["location"] == "custom",
      let url = registry["customUrl"]?.stringValue?.trimmingCharacters(in: .whitespaces), !url.isEmpty
    {
      extensionRegistryCustomUrl = url
    } else {
      extensionRegistryCustomUrl = nil
    }
    marketplaceIndexUrl = nonEmpty("marketplaceIndexUrl")
  }

  /// The theme preferences of an earlier Freelens, as `migrateLegacyThemePreferences` turns them.
  static func migratingLegacyThemes(_ stored: [String: JSONValue]) -> [String: JSONValue] {
    var result = stored
    let colorTheme = result.removeValue(forKey: "colorTheme")
    if let colorTheme, colorTheme != .null, result["theme"] == nil, result["themeVariant"] == nil {
      result["theme"] = .string(PreferenceDefaults.theme)
      result["themeVariant"] =
        colorTheme == "system" ? "system" : colorTheme == "Light" ? "light" : "dark"
    }
    if result["terminalTheme"] == "Dark" || result["terminalTheme"] == "Light" {
      result["terminalThemeVariant"] = result["terminalTheme"] == "Light" ? "light" : "dark"
      result["terminalTheme"] = .string(PreferenceDefaults.theme)
    }
    return result
  }
}

/// What a preference is when the store has nothing for it, where it depends on the machine.
public struct PreferenceDefaults: Equatable, Sendable {
  /// The built-in theme.
  public static let theme = "freelens"

  /// The time zone of the system.
  public var timezone: String
  /// The files and folders that are synced when the store names none: `~/.kube`.
  public var kubeconfigSyncPaths: [String]

  public init(timezone: String, kubeconfigSyncPaths: [String]) {
    self.timezone = timezone
    self.kubeconfigSyncPaths = kubeconfigSyncPaths
  }

  /// The defaults of this machine, as main computes them.
  public static var system: PreferenceDefaults {
    PreferenceDefaults(
      timezone: TimeZone.current.identifier,
      kubeconfigSyncPaths: [(realHomeDirectory as NSString).appendingPathComponent(".kube")])
  }

  /// The home directory of the user, also when the app runs in a sandbox.
  static var realHomeDirectory: String {
    if let entry = getpwuid(getuid()), let directory = entry.pointee.pw_dir {
      return String(cString: directory)
    }
    return NSHomeDirectory()
  }
}

public enum ThemeVariant: String, CaseIterable, Sendable {
  case system, dark, light
}

public enum TerminalThemeVariant: String, Sendable {
  case dark, light
}

public enum OverviewStyle: String, CaseIterable, Sendable {
  case charts, cards
}

/// The steps of the zoom, in percent (`features/zoom/common/zoom-steps.ts`).
public enum ZoomSteps {
  public static let all = [67, 75, 80, 90, 100, 110, 125, 150, 175, 200]
  public static let `default` = 100
}

/// The limits of `logViewerPreferences.maxCombinedLogsPods`.
public enum CombinedLogsPods {
  public static let `default` = 20
  public static let minimum = 1
  public static let maximum = 100
  /// How many pods the logs tab asks at a time (`maxConcurrentLogRequests`).
  public static let concurrentRequests = 5

  /// The value in its range, as `clampMaxCombinedLogsPods` brings it: a value that is not a
  /// number gives the default. A number rounds half up, as `Math.round`.
  public static func clamp(_ value: JSONValue?) -> Int {
    guard case .number(let number)? = value, number.isFinite else { return `default` }
    return clamp(number)
  }

  public static func clamp(_ number: Double) -> Int {
    guard number.isFinite else { return `default` }
    return min(maximum, max(minimum, Int((number + 0.5).rounded(.down))))
  }
}

/// The mirrors that kubectl downloads from (`packageMirrors`).
public enum DownloadMirror {
  public static let defaultId = "default"
  public static let customId = "custom"
  public static let ids = [defaultId, customId]

  public static func label(_ id: String) -> String {
    id == customId ? "Custom" : "Default (Google)"
  }
}

/// The settings of the editor (`EditorConfiguration`).
public struct EditorConfiguration: Equatable, Sendable {
  public static let lineNumberOptions = ["on", "off", "relative", "interval"]
  public static let minimapSides = ["left", "right"]

  public var tabSize: Double
  public var lineNumbers: String
  public var fontSize: Double
  public var fontFamily: String
  public var minimapEnabled: Bool
  public var minimapSide: String?
  /// What the store has besides the known fields, kept as it is.
  var extra: [String: JSONValue] = [:]
  var minimapExtra: [String: JSONValue] = [:]

  public static let `default` = EditorConfiguration(stored: nil)

  /// The settings of `stored` over the defaults, as `merge(defaultEditorConfig, stored)`.
  init(stored: JSONValue?) {
    var members: [String: JSONValue] = [:]
    if case .object(let object)? = stored { members = object }
    tabSize = members.removeValue(forKey: "tabSize").flatMap(Self.number) ?? 2
    lineNumbers = members.removeValue(forKey: "lineNumbers")?.stringValue ?? "on"
    fontSize = members.removeValue(forKey: "fontSize").flatMap(Self.number) ?? 12
    fontFamily = members.removeValue(forKey: "fontFamily")?.stringValue ?? "RobotoMono"
    var minimap: [String: JSONValue] = [:]
    if case .object(let object)? = members.removeValue(forKey: "minimap") { minimap = object }
    if case .bool(let enabled)? = minimap.removeValue(forKey: "enabled") {
      minimapEnabled = enabled
    } else {
      minimapEnabled = true
    }
    switch minimap.removeValue(forKey: "side") {
    case .string(let side)?: minimapSide = side
    case .null?: minimapSide = nil
    default: minimapSide = "right"
    }
    minimapExtra = minimap
    extra = members
  }

  static func number(_ value: JSONValue) -> Double? {
    if case .number(let number) = value { return number }
    return nil
  }

  /// The whole configuration, as `toStore` keeps it.
  var json: JSONValue {
    var members = extra
    members["tabSize"] = .number(tabSize)
    members["lineNumbers"] = .string(lineNumbers)
    members["fontSize"] = .number(fontSize)
    members["fontFamily"] = .string(fontFamily)
    var minimap = minimapExtra
    minimap["enabled"] = .bool(minimapEnabled)
    if let minimapSide { minimap["side"] = .string(minimapSide) }
    members["minimap"] = .object(minimap)
    return .object(members)
  }
}

/// The settings of the terminal (`TerminalConfig`).
public struct TerminalConfiguration: Equatable, Sendable {
  public var fontSize: Double
  public var fontFamily: String
  var extra: [String: JSONValue] = [:]

  init(stored: JSONValue?) {
    var members: [String: JSONValue] = [:]
    if case .object(let object)? = stored { members = object }
    fontSize = members.removeValue(forKey: "fontSize").flatMap(EditorConfiguration.number) ?? 12
    fontFamily = members.removeValue(forKey: "fontFamily")?.stringValue ?? TerminalFonts.defaultName
    extra = members
  }

  var json: JSONValue {
    var members = extra
    members["fontSize"] = .number(fontSize)
    members["fontFamily"] = .string(fontFamily)
    return .object(members)
  }
}

/// The fonts the terminal offers, in the registration order of `features/terminal/renderer/fonts`,
/// by name and alias. Ubuntu Mono is bundled there but not registered, so it is not offered.
public enum TerminalFonts {
  public static let defaultName = "RobotoMono"
  public static let all: [(name: String, alias: String?)] = [
    ("AnonymicePro", "Anonymous Pro"),
    ("BlexMono", "IBM Plex Mono"),
    ("FiraCode", nil),
    ("JetBrainsMono", "JetBrains Mono"),
    ("Red Hat Mono", nil),
    ("RobotoMono", nil),
    ("SauceCodePro", "Source Code Pro"),
    ("SpaceMono", "Space Mono"),
  ]
}

/// A synced kubeconfig file or folder, with what else the store has for it, such as its `type`.
public struct KubeconfigSyncEntry: Equatable, Sendable, Identifiable {
  public var filePath: String
  public var rest: [String: JSONValue]

  public var id: String { filePath }

  public init(filePath: String, rest: [String: JSONValue] = [:]) {
    self.filePath = filePath
    self.rest = rest
  }

  init?(json: JSONValue) {
    guard case .object(var members) = json, let path = members.removeValue(forKey: "filePath")?.stringValue else {
      return nil
    }
    self.init(filePath: path, rest: members)
  }

  var json: JSONValue {
    var members = rest
    members["filePath"] = .string(filePath)
    return .object(members)
  }
}

/// The original order of the sidebar of a cluster (`sidebarMenuItemIds`), which Reset stores.
public enum SidebarMenuOrder {
  public static let original: [String: Int] = [
    "sidebar-item-favorites": 0,
    "sidebar-item-cluster-overview": 10,
    "sidebar-item-nodes": 20,
    "sidebar-item-workloads": 30,
    "sidebar-item-config": 40,
    "sidebar-item-network": 50,
    "sidebar-item-storage": 60,
    "sidebar-item-namespaces": 70,
    "sidebar-item-events": 80,
    "sidebar-item-helm": 90,
    "sidebar-item-user-management": 100,
    "sidebar-item-custom-resources": 110,
  ]
}

/// The default addresses of the marketplace and the registry.
public enum MarketplaceDefaults {
  public static let registryUrl = "https://registry.npmjs.org"
  public static let indexUrl =
    "https://raw.githubusercontent.com/freelensapp/freelens-marketplace/refs/heads/v1/extensions.json"
}
