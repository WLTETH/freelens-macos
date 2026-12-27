/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation
import SidecarClient
import Testing

@testable import AppFeatures

let testDefaults = PreferenceDefaults(timezone: "Europe/Berlin", kubeconfigSyncPaths: ["/Users/u/.kube"])

/// `fromStore` of each descriptor of `preference-descriptors.injectable.ts`.
@Suite struct UserPreferencesFromStoreTests {
  @Test func anEmptyStoreGivesTheDefaults() {
    let preferences = UserPreferences(stored: [:], defaults: testDefaults)
    #expect(preferences.httpsProxy == nil)
    #expect(preferences.shell == nil)
    #expect(preferences.theme == "freelens")
    #expect(preferences.themeVariant == .system)
    #expect(preferences.accentColorDark == nil)
    #expect(preferences.overviewStyle == .charts)
    #expect(preferences.zoom == 100)
    #expect(preferences.terminalTheme == "")
    #expect(preferences.terminalThemeVariant == .dark)
    #expect(preferences.localeTimezone == "Europe/Berlin")
    #expect(preferences.allowUntrustedCAs == false)
    #expect(preferences.downloadMirror == "default")
    #expect(preferences.downloadCustomMirror == "")
    #expect(preferences.downloadKubectlBinaries == true)
    #expect(preferences.helmServerSide == true)
    #expect(preferences.openAtLogin == false)
    #expect(preferences.showTrayIcon == true)
    #expect(preferences.hotbarAutoHide == false)
    #expect(preferences.maxCombinedLogsPods == 20)
    #expect(preferences.terminalCopyOnSelect == false)
    #expect(preferences.syncKubeconfigEntries == [KubeconfigSyncEntry(filePath: "/Users/u/.kube")])
    #expect(preferences.editorConfiguration == EditorConfiguration.default)
    #expect(preferences.editorConfiguration.tabSize == 2)
    #expect(preferences.editorConfiguration.lineNumbers == "on")
    #expect(preferences.editorConfiguration.fontSize == 12)
    #expect(preferences.editorConfiguration.fontFamily == "RobotoMono")
    #expect(preferences.editorConfiguration.minimapEnabled)
    #expect(preferences.editorConfiguration.minimapSide == "right")
    #expect(preferences.terminalConfig.fontSize == 12)
    #expect(preferences.terminalConfig.fontFamily == "RobotoMono")
    #expect(preferences.extensionRegistryCustomUrl == nil)
    #expect(preferences.marketplaceIndexUrl == nil)
  }

  @Test func readsStoredValues() {
    let preferences = UserPreferences(
      stored: [
        "httpsProxy": "http://proxy:8080", "shell": "/bin/bash", "theme": "dracula", "themeVariant": "light",
        "accentColorDark": "#2196f3", "overviewStyle": "cards", "zoom": 125, "terminalTheme": "ayu",
        "terminalThemeVariant": "light", "localeTimezone": "UTC", "allowUntrustedCAs": true,
        "downloadMirror": "custom", "downloadCustomMirror": "https://m", "downloadKubectlBinaries": false,
        "kubectlBinariesPath": "/k", "helmServerSide": false, "openAtLogin": true, "showTrayIcon": false,
        "hotbarAutoHide": true, "logViewerPreferences": ["maxCombinedLogsPods": 7], "terminalCopyOnSelect": true,
        "syncKubeconfigEntries": [["filePath": "/a", "type": "file"]],
        "editorConfiguration": ["tabSize": 4, "minimap": ["side": "left"]],
        "terminalConfig": ["fontSize": 15],
        "extensionRegistryUrl": ["location": "custom", "customUrl": " https://r "],
        "marketplaceIndexUrl": "https://i",
      ], defaults: testDefaults)
    #expect(preferences.httpsProxy == "http://proxy:8080")
    #expect(preferences.theme == "dracula")
    #expect(preferences.themeVariant == .light)
    #expect(preferences.overviewStyle == .cards)
    #expect(preferences.zoom == 125)
    #expect(preferences.terminalThemeVariant == .light)
    #expect(preferences.localeTimezone == "UTC")
    #expect(preferences.downloadMirror == "custom")
    #expect(preferences.downloadKubectlBinaries == false)
    #expect(preferences.helmServerSide == false)
    #expect(preferences.showTrayIcon == false)
    #expect(preferences.maxCombinedLogsPods == 7)
    #expect(preferences.syncKubeconfigEntries == [KubeconfigSyncEntry(filePath: "/a", rest: ["type": "file"])])
    #expect(preferences.editorConfiguration.tabSize == 4)
    #expect(preferences.editorConfiguration.minimapSide == "left")
    #expect(preferences.editorConfiguration.minimapEnabled)
    #expect(preferences.terminalConfig.fontSize == 15)
    #expect(preferences.terminalConfig.fontFamily == "RobotoMono")
    #expect(preferences.extensionRegistryCustomUrl == "https://r")
  }

  @Test func outOfRangeValuesFallBack() {
    let preferences = UserPreferences(
      stored: [
        "zoom": 99, "themeVariant": "sepia", "downloadMirror": "china", "logViewerPreferences": ["maxCombinedLogsPods": 500],
        "extensionRegistryUrl": ["location": "custom", "customUrl": "  "], "localeTimezone": "",
      ], defaults: testDefaults)
    #expect(preferences.zoom == 100)
    #expect(preferences.themeVariant == .system)
    #expect(preferences.downloadMirror == "default")
    #expect(preferences.maxCombinedLogsPods == 100)
    #expect(preferences.extensionRegistryCustomUrl == nil)
    #expect(preferences.localeTimezone == "Europe/Berlin")
    #expect(CombinedLogsPods.clamp(.string("x")) == 20)
    #expect(CombinedLogsPods.clamp(0.4) == 1)
    #expect(CombinedLogsPods.clamp(2.5) == 3)
  }

  @Test func migratesLegacyThemes() {
    let light = UserPreferences(stored: ["colorTheme": "Light", "terminalTheme": "Dark"], defaults: testDefaults)
    #expect(light.theme == "freelens")
    #expect(light.themeVariant == .light)
    #expect(light.terminalTheme == "freelens")
    #expect(light.terminalThemeVariant == .dark)
    #expect(UserPreferences(stored: ["colorTheme": "system"], defaults: testDefaults).themeVariant == .system)
    #expect(UserPreferences(stored: ["colorTheme": "Other"], defaults: testDefaults).themeVariant == .dark)
    #expect(
      UserPreferences(stored: ["colorTheme": "Light", "theme": "ayu"], defaults: testDefaults).themeVariant == .system)
  }
}

/// `toStore` of each descriptor: a default is left out of the store.
@Suite struct PreferenceChangeTests {
  func applying(_ change: PreferenceChange, to start: [String: JSONValue] = [:]) -> [String: JSONValue] {
    var object = start
    change.apply(to: &object, defaults: testDefaults)
    return object
  }

  @Test func defaultsAreRemoved() {
    let full: [String: JSONValue] = [
      "httpsProxy": "x", "shell": "x", "theme": "ayu", "themeVariant": "dark", "accentColorDark": "#000000",
      "accentColorLight": "#000000", "overviewStyle": "cards", "zoom": 125, "terminalTheme": "ayu",
      "terminalThemeVariant": "light", "localeTimezone": "UTC", "allowUntrustedCAs": true, "downloadMirror": "custom",
      "downloadCustomMirror": "x", "downloadKubectlBinaries": false, "downloadBinariesPath": "x",
      "kubectlBinariesPath": "x", "helmBinariesPath": "x", "helmServerSide": false, "openAtLogin": true,
      "showTrayIcon": false, "hotbarAutoHide": true, "terminalCopyOnSelect": true, "marketplaceIndexUrl": "x",
      "extensionRegistryUrl": ["location": "custom", "customUrl": "https://r"],
      "logViewerPreferences": ["maxCombinedLogsPods": 3], "syncKubeconfigEntries": [["filePath": "/a"]],
    ]
    let changes: [PreferenceChange] = [
      .httpsProxy(""), .shell(""), .theme("freelens"), .themeVariant(.system), .accentColorDark(nil),
      .accentColorLight(""), .overviewStyle(.charts), .zoom(100), .terminalTheme("", .dark),
      .localeTimezone("Europe/Berlin"), .allowUntrustedCAs(false), .downloadMirror("default"),
      .downloadCustomMirror(""), .downloadKubectlBinaries(true), .downloadBinariesPath(""), .kubectlBinariesPath(""),
      .helmBinariesPath(""), .helmServerSide(true), .openAtLogin(false), .showTrayIcon(true), .hotbarAutoHide(false),
      .terminalCopyOnSelect(false), .marketplaceIndexUrl(nil), .extensionRegistry(customUrl: nil),
      .maxCombinedLogsPods(20), .syncKubeconfigEntries([KubeconfigSyncEntry(filePath: "/Users/u/.kube", rest: ["type": "folder"])]),
    ]
    var object = full
    for change in changes {
      change.apply(to: &object, defaults: testDefaults)
    }
    #expect(object == [:])
  }

  @Test func valuesAreStoredAsElectronStoresThem() {
    #expect(applying(.zoom(150)) == ["zoom": 150])
    #expect(applying(.zoom(99)) == [:])
    #expect(applying(.themeVariant(.light)) == ["themeVariant": "light"])
    #expect(applying(.terminalTheme("ayu", .light)) == ["terminalTheme": "ayu", "terminalThemeVariant": "light"])
    #expect(applying(.terminalTheme("ayu", .dark)) == ["terminalTheme": "ayu"])
    #expect(applying(.downloadKubectlBinaries(false)) == ["downloadKubectlBinaries": false])
    #expect(applying(.showTrayIcon(false)) == ["showTrayIcon": false])
    #expect(applying(.openAtLogin(true)) == ["openAtLogin": true])
    #expect(applying(.localeTimezone("UTC")) == ["localeTimezone": "UTC"])
    #expect(
      applying(.extensionRegistry(customUrl: "https://r"))
        == ["extensionRegistryUrl": ["location": "custom", "customUrl": "https://r"]])
    #expect(
      applying(.syncKubeconfigEntries([KubeconfigSyncEntry(filePath: "/a", rest: ["type": "file"])]))
        == ["syncKubeconfigEntries": [["filePath": "/a", "type": "file"]]])
    #expect(applying(.syncKubeconfigEntries([])) == ["syncKubeconfigEntries": []])
    let order = applying(.resetClusterPageMenuOrder)["clusterPageMenuOrder"]
    #expect(order?["sidebar-item-favorites"] == 0)
    #expect(order?["sidebar-item-custom-resources"] == 110)
  }

  @Test func logViewerPreferencesKeepOnlyWhatDiffers() {
    #expect(applying(.maxCombinedLogsPods(7)) == ["logViewerPreferences": ["maxCombinedLogsPods": 7]])
    #expect(applying(.maxCombinedLogsPods(500)) == ["logViewerPreferences": ["maxCombinedLogsPods": 100]])
    let withTimestamps = applying(
      .maxCombinedLogsPods(20), to: ["logViewerPreferences": ["showTimestamps": true, "maxCombinedLogsPods": 9]])
    #expect(withTimestamps == ["logViewerPreferences": ["showTimestamps": true]])
  }

  @Test func editorAndTerminalConfigurationsAreStoredWhole() {
    var editor = EditorConfiguration.default
    editor.tabSize = 4
    editor.minimapSide = "left"
    #expect(
      applying(.editorConfiguration(editor))
        == [
          "editorConfiguration": [
            "tabSize": 4, "lineNumbers": "on", "fontSize": 12, "fontFamily": "RobotoMono",
            "minimap": ["enabled": true, "side": "left"],
          ]
        ])
    var terminal = UserPreferences(stored: ["terminalConfig": ["fontSize": 14, "other": 1]], defaults: testDefaults)
      .terminalConfig
    terminal.fontFamily = "FiraCode"
    #expect(
      applying(.terminalConfig(terminal))
        == ["terminalConfig": ["fontSize": 14, "fontFamily": "FiraCode", "other": 1]])
  }

  @Test func eachChangeReadsBackAsItWasSet() {
    var object: [String: JSONValue] = [:]
    for change: PreferenceChange in [
      .httpsProxy("http://p"), .theme("ayu"), .themeVariant(.dark), .zoom(80), .maxCombinedLogsPods(33),
      .accentColorLight("#123456"), .helmServerSide(false), .downloadMirror("custom"),
    ] {
      change.apply(to: &object, defaults: testDefaults)
    }
    let preferences = UserPreferences(stored: object, defaults: testDefaults)
    #expect(preferences.httpsProxy == "http://p")
    #expect(preferences.theme == "ayu")
    #expect(preferences.themeVariant == .dark)
    #expect(preferences.zoom == 80)
    #expect(preferences.maxCombinedLogsPods == 33)
    #expect(preferences.accentColorLight == "#123456")
    #expect(preferences.helmServerSide == false)
    #expect(preferences.downloadMirror == "custom")
  }
}

@Suite struct ThemeCatalogTests {
  @Test func listsTheBuiltInThemesFirstThenTheImportedOnesByName() {
    let catalog = ThemeCatalog(
      importedState: [
        "themes": [
          ["theme": ["metadata": ["name": "zed"], "spec": ["displayName": "Zed", "light": ["colors": ["primary": "#111111"]]]]],
          ["theme": ["metadata": ["name": "abc"], "spec": ["displayName": "Abc", "dark": ["colors": [:]]]]],
        ],
        "invalidFiles": [["fileName": "bad.yaml", "error": "no"]],
      ])
    #expect(catalog.themes.map(\.name) == [
      "freelens", "ayu", "ayu-mirage", "dracula", "graphite", "catppuccin", "solarized", "high-contrast", "abc", "zed",
    ])
    let zed = catalog.theme(named: "zed")
    #expect(!zed.isBuiltIn)
    #expect(zed.variants.map(\.variant) == [.light])
    #expect(zed.colors(for: .dark)?.primary == "#111111")
    #expect(zed.colors(for: .light)?.mainBackground == "#f1f1f1")
    #expect(catalog.invalidFiles == [InvalidThemeFile(fileName: "bad.yaml", error: "no")])
    #expect(catalog.theme(named: "missing").name == "freelens")
  }

  @Test func terminalThemeOptionsAndSelection() {
    let catalog = ThemeCatalog(
      importedState: [
        "themes": [["theme": ["metadata": ["name": "one"], "spec": ["displayName": "One", "light": ["colors": [:]]]]]]
      ])
    let options = catalog.terminalThemeOptions
    #expect(options.first?.value == "freelens:dark")
    #expect(options.first?.label == "Freelens (Dark)")
    #expect(options.last?.value == "one:light")
    #expect(options.last?.label == "One")
    #expect(catalog.selectedTerminalTheme(name: "", variant: .dark) == "")
    #expect(catalog.selectedTerminalTheme(name: "ayu", variant: .light) == "ayu:light")
    #expect(catalog.selectedTerminalTheme(name: "one", variant: .dark) == "one:light")
    #expect(catalog.selectedTerminalTheme(name: "gone", variant: .dark) == "")
  }
}

@Suite struct PreferencesHelpersTests {
  @Test func publicHelmRepositoriesAreUniqueByNameAndSorted() {
    let response: JSONValue = [
      "data": [
        ["attributes": ["repo": ["name": "zeta", "url": "https://z"]]],
        ["attributes": ["repo": ["name": "alpha", "url": "https://a1"]]],
        ["attributes": ["repo": ["name": "alpha", "url": "https://a2"]]],
      ]
    ]
    let repos = HelmRepository.publicRepositories(fromSearch: response)
    #expect(repos.map(\.name) == ["alpha", "zeta"])
    #expect(repos.first?.url == "https://a2")
  }

  @Test func helmRepositoryKeepsWhatMainSent() {
    let repo = HelmRepository(json: ["name": "n", "url": "u", "cacheFilePath": "/c", "extraField": 1])
    #expect(repo?.json["cacheFilePath"] == "/c")
    #expect(repo?.json["extraField"] == 1)
  }

  @Test func themeImportResponses() {
    #expect(ThemeImportResponse(["status": "canceled"]) == .canceled)
    #expect(ThemeImportResponse(["status": "invalid", "source": "s", "error": "e"]) == .invalid(source: "s", error: "e"))
    #expect(
      ThemeImportResponse([
        "status": "conflict", "importId": "1", "displayName": "D",
        "conflicts": [["kind": "same-name", "fileName": "f.yaml", "displayName": "D"]],
      ]) == .conflict(importId: "1", displayName: "D", conflicts: ["the imported theme of the same name, D, in f.yaml"]))
    #expect(
      ThemeImportResponse(["status": "imported", "displayName": "D", "unknownTokens": ["x"]])
        == .imported(displayName: "D", unknownTokens: ["x"]))
  }

  @Test func timezoneLabelsAndOptions() {
    #expect(Timezones.label("America/Argentina/Buenos_Aires") == "America/Argentina/Buenos Aires")
    #expect(Timezones.label("A_B_C") == "A B_C")
    #expect(Timezones.all.contains("UTC"))
    #expect(Timezones.options(including: "US/Pacific").first == "US/Pacific")
  }

  @Test func terminalFontChoiceMatchesAliases() {
    #expect(TerminalFontChoice.selected("JetBrains Mono") == "JetBrainsMono")
    #expect(TerminalFontChoice.options(for: "Menlo").first == "Menlo")
    #expect(TerminalFontChoice.options(for: "RobotoMono") == TerminalFonts.all.map(\.name))
  }

  @Test func urlRules() {
    #expect(URLRules.isEmptyOrHttps(""))
    #expect(URLRules.isEmptyOrHttps("https://x/y.json"))
    #expect(!URLRules.isEmptyOrHttps("http://x"))
    #expect(URLRules.isEmptyOrUrl("http://x"))
    #expect(!URLRules.isEmptyOrUrl("not a url"))
  }

  @Test func hexColors() {
    #expect(HexColor.components("#fff")?.0 == 1)
    #expect(HexColor.components("red") == nil)
    #expect(HexColor.hex(HexColor.color("#2196f3")) == "#2196f3")
  }
}
