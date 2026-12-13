/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import SidecarClient

/// A change of one preference. `apply` writes it into the `preferences` object of the store as
/// the `toStore` of its descriptor does: a value that is the default is removed.
public enum PreferenceChange: Equatable, Sendable {
  case httpsProxy(String)
  case shell(String)
  case theme(String)
  case themeVariant(ThemeVariant)
  case accentColorDark(String?)
  case accentColorLight(String?)
  case overviewStyle(OverviewStyle)
  case zoom(Int)
  /// The terminal theme, `""` to match the theme of the app, with its variant.
  case terminalTheme(String, TerminalThemeVariant)
  case localeTimezone(String)
  case allowUntrustedCAs(Bool)
  case downloadMirror(String)
  case downloadCustomMirror(String)
  case downloadKubectlBinaries(Bool)
  case downloadBinariesPath(String)
  case kubectlBinariesPath(String)
  case helmBinariesPath(String)
  case helmServerSide(Bool)
  case openAtLogin(Bool)
  case showTrayIcon(Bool)
  case hotbarAutoHide(Bool)
  case maxCombinedLogsPods(Int)
  case terminalCopyOnSelect(Bool)
  case syncKubeconfigEntries([KubeconfigSyncEntry])
  case editorConfiguration(EditorConfiguration)
  case terminalConfig(TerminalConfiguration)
  /// The custom extension registry, or `nil` for the default one.
  case extensionRegistry(customUrl: String?)
  case marketplaceIndexUrl(String?)
  /// Sets the order of the sidebar of a cluster back to the original one.
  case resetClusterPageMenuOrder

  public func apply(to preferences: inout [String: JSONValue], defaults: PreferenceDefaults) {
    func set(_ key: String, _ value: JSONValue?) {
      preferences[key] = value
    }
    func string(_ value: String?) -> JSONValue? {
      value.flatMap { $0.isEmpty ? nil : .string($0) }
    }
    /// A switch that is off by default: stored only when on.
    func onlyWhenOn(_ value: Bool) -> JSONValue? { value ? .bool(true) : nil }
    /// A switch that is on by default: stored only when off.
    func onlyWhenOff(_ value: Bool) -> JSONValue? { value ? nil : .bool(false) }

    switch self {
    case .httpsProxy(let value): set("httpsProxy", string(value))
    case .shell(let value): set("shell", string(value))
    case .theme(let value): set("theme", value == PreferenceDefaults.theme ? nil : string(value))
    case .themeVariant(let value): set("themeVariant", value == .system ? nil : .string(value.rawValue))
    case .accentColorDark(let value): set("accentColorDark", string(value))
    case .accentColorLight(let value): set("accentColorLight", string(value))
    case .overviewStyle(let value): set("overviewStyle", value == .cards ? "cards" : nil)
    case .zoom(let value):
      set("zoom", ZoomSteps.all.contains(value) && value != ZoomSteps.default ? .number(Double(value)) : nil)
    case .terminalTheme(let name, let variant):
      set("terminalTheme", string(name))
      set("terminalThemeVariant", variant == .light ? "light" : nil)
    case .localeTimezone(let value): set("localeTimezone", value == defaults.timezone ? nil : string(value))
    case .allowUntrustedCAs(let value): set("allowUntrustedCAs", onlyWhenOn(value))
    case .downloadMirror(let value): set("downloadMirror", value == DownloadMirror.defaultId ? nil : .string(value))
    case .downloadCustomMirror(let value): set("downloadCustomMirror", string(value))
    case .downloadKubectlBinaries(let value): set("downloadKubectlBinaries", onlyWhenOff(value))
    case .downloadBinariesPath(let value): set("downloadBinariesPath", string(value))
    case .kubectlBinariesPath(let value): set("kubectlBinariesPath", string(value))
    case .helmBinariesPath(let value): set("helmBinariesPath", string(value))
    case .helmServerSide(let value): set("helmServerSide", onlyWhenOff(value))
    case .openAtLogin(let value): set("openAtLogin", onlyWhenOn(value))
    case .showTrayIcon(let value): set("showTrayIcon", onlyWhenOff(value))
    case .hotbarAutoHide(let value): set("hotbarAutoHide", onlyWhenOn(value))
    case .maxCombinedLogsPods(let value):
      set("logViewerPreferences", Self.logViewerPreferences(preferences["logViewerPreferences"], maxPods: value))
    case .terminalCopyOnSelect(let value): set("terminalCopyOnSelect", onlyWhenOn(value))
    case .syncKubeconfigEntries(let entries):
      let paths = Set(entries.map(\.filePath))
      let isDefault =
        entries.count == defaults.kubeconfigSyncPaths.count && defaults.kubeconfigSyncPaths.allSatisfy(paths.contains)
      set("syncKubeconfigEntries", isDefault ? nil : .array(entries.map(\.json)))
    case .editorConfiguration(let value): set("editorConfiguration", value.json)
    case .terminalConfig(let value): set("terminalConfig", value.json)
    case .extensionRegistry(let customUrl):
      set("extensionRegistryUrl", customUrl.map { ["location": "custom", "customUrl": .string($0)] })
    case .marketplaceIndexUrl(let value): set("marketplaceIndexUrl", string(value))
    case .resetClusterPageMenuOrder:
      set("clusterPageMenuOrder", .object(SidebarMenuOrder.original.mapValues { .number(Double($0)) }))
    }
  }

  /// The settings of the log viewer with another number of pods, as `toStore` of
  /// `logViewerPreferences` keeps them: only what differs from the defaults.
  static func logViewerPreferences(_ stored: JSONValue?, maxPods: Int) -> JSONValue? {
    let defaults: [String: JSONValue] = [
      "showTimestamps": false, "showWordWrap": true,
      "maxCombinedLogsPods": .number(Double(CombinedLogsPods.default)),
    ]
    var current = defaults
    if case .object(let members)? = stored {
      for key in defaults.keys {
        if let value = members[key] { current[key] = value }
      }
    }
    current["maxCombinedLogsPods"] = .number(Double(CombinedLogsPods.clamp(Double(maxPods))))
    let kept = current.filter { defaults[$0.key] != $0.value }
    return kept.isEmpty ? nil : .object(kept)
  }
}
