/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation
import SidecarClient
import Testing

@testable import AppFeatures

/// Writes every preference through a real sidecar into a temporary data directory, checks the
/// file main writes, and reads the preferences back in a second sidecar. It runs only when
/// `FREELENS_SIDECAR_APP` names a built `Freelens Sidecar.app`, so a plain `swift test` skips it.
private let sidecarApp = ProcessInfo.processInfo.environment["FREELENS_SIDECAR_APP"]

@MainActor
@Suite(.enabled(if: sidecarApp != nil), .serialized) struct PreferencesSidecarRoundTripTests {
  /// One change for each preference the window shows, to a value that is not the default.
  static func changes(defaults: PreferenceDefaults) -> [PreferenceChange] {
    var editor = EditorConfiguration.default
    editor.tabSize = 4
    editor.lineNumbers = "relative"
    editor.fontSize = 14
    editor.fontFamily = "Menlo"
    editor.minimapEnabled = false
    editor.minimapSide = "left"
    var terminal = UserPreferences(stored: [:], defaults: defaults).terminalConfig
    terminal.fontSize = 16
    terminal.fontFamily = "FiraCode"
    let timezone = defaults.timezone == "UTC" ? "Asia/Tokyo" : "UTC"
    return [
      .openAtLogin(true), .hotbarAutoHide(true), .showTrayIcon(false), .resetClusterPageMenuOrder,
      .localeTimezone(timezone), .themeVariant(.light), .accentColorDark("#2196f3"), .accentColorLight("#123abc"),
      .zoom(125), .overviewStyle(.cards), .theme("dracula"), .httpsProxy("http://proxy.example:8080"),
      .allowUntrustedCAs(true), .downloadKubectlBinaries(false), .downloadMirror("custom"),
      .downloadCustomMirror("https://mirror.example/kubectl"), .downloadBinariesPath("/tmp/binaries"),
      .kubectlBinariesPath("/usr/local/bin/kubectl"), .helmBinariesPath("/usr/local/bin/helm"),
      .helmServerSide(false), .syncKubeconfigEntries([KubeconfigSyncEntry(filePath: "/tmp/kube", rest: ["type": "folder"])]),
      .maxCombinedLogsPods(42), .editorConfiguration(editor), .shell("/bin/zsh"), .terminalCopyOnSelect(true),
      .terminalTheme("ayu", .light), .terminalConfig(terminal),
      .marketplaceIndexUrl("https://index.example/extensions.json"),
      .extensionRegistry(customUrl: "https://registry.example"),
    ]
  }

  @Test func everyPreferenceRoundTripsThroughMain() async throws {
    let directory = URL(filePath: NSTemporaryDirectory()).appending(path: "freelens-preferences-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }

    let defaults = PreferenceDefaults.system
    let changes = Self.changes(defaults: defaults)

    // The first sidecar: write each preference.
    let written: UserPreferences
    let storeFile: URL
    var expected: [String: JSONValue] = [:]
    do {
      let sidecar = try await RunningSidecar.start(dataDirectory: directory)
      let model = PreferencesModel(defaults: defaults)
      await model.connect(to: sidecar.channel)
      #expect(model.loadState == .loaded)
      expected = PreferencesModel.preferencesObject(of: model.store)
      for change in changes {
        model.change(change)
        change.apply(to: &expected, defaults: defaults)
      }
      await model.flush()
      written = model.preferences

      let paths = try await sidecar.channel.request("app-paths")
      let userData = try #require(paths["userData"]?.stringValue)
      storeFile = URL(filePath: userData).appending(path: "lens-user-store.json")
      // Main writes the file when it applies the store; wait for the last change.
      try await waitForFile(storeFile) { Self.preferences(in: $0) == expected }
      await sidecar.stop()
    }

    let file = try Self.preferences(in: Data(contentsOf: storeFile))
    #expect(file == expected, "The file has what Electron writes for the same values")

    // The second sidecar: read them back.
    let sidecar = try await RunningSidecar.start(dataDirectory: directory)
    let model = PreferencesModel(defaults: defaults)
    await model.connect(to: sidecar.channel)
    #expect(model.loadState == .loaded)
    #expect(model.preferences == written)
    #expect(model.preferences.zoom == 125)
    #expect(model.preferences.terminalConfig.fontFamily == "FiraCode")
    #expect(model.preferences.syncKubeconfigEntries.map(\.filePath) == ["/tmp/kube"])

    // And back to the defaults, which leaves them out of the file.
    let resets: [PreferenceChange] = [
      .openAtLogin(false), .hotbarAutoHide(false), .showTrayIcon(true), .localeTimezone(defaults.timezone),
      .themeVariant(.system), .accentColorDark(nil), .accentColorLight(nil), .zoom(100), .overviewStyle(.charts),
      .theme("freelens"), .httpsProxy(""), .allowUntrustedCAs(false), .downloadKubectlBinaries(true),
      .downloadMirror("default"), .downloadCustomMirror(""), .downloadBinariesPath(""), .kubectlBinariesPath(""),
      .helmBinariesPath(""), .helmServerSide(true), .maxCombinedLogsPods(20), .shell(""),
      .terminalCopyOnSelect(false), .terminalTheme("", .dark), .marketplaceIndexUrl(nil),
      .extensionRegistry(customUrl: nil),
      .syncKubeconfigEntries(defaults.kubeconfigSyncPaths.map { KubeconfigSyncEntry(filePath: $0) }),
    ]
    for change in resets { model.change(change) }
    await model.flush()
    let resetKeys = [
      "openAtLogin", "hotbarAutoHide", "showTrayIcon", "localeTimezone", "themeVariant", "accentColorDark",
      "accentColorLight", "zoom", "overviewStyle", "theme", "httpsProxy", "allowUntrustedCAs",
      "downloadKubectlBinaries", "downloadMirror", "downloadCustomMirror", "downloadBinariesPath",
      "kubectlBinariesPath", "helmBinariesPath", "helmServerSide", "logViewerPreferences", "shell",
      "terminalCopyOnSelect", "terminalTheme", "terminalThemeVariant", "marketplaceIndexUrl",
      "extensionRegistryUrl", "syncKubeconfigEntries",
    ]
    try await waitForFile(storeFile) { data in
      let preferences = Self.preferences(in: data) ?? [:]
      return resetKeys.allSatisfy { preferences[$0] == nil }
    }
    await sidecar.stop()
  }

  static func preferences(in data: Data) -> [String: JSONValue]? {
    guard let store = try? JSONValue.parse(data) else { return nil }
    return PreferencesModel.preferencesObject(of: store)
  }

  private func waitForFile(_ file: URL, until condition: (Data) -> Bool) async throws {
    let deadline = ContinuousClock.now + .seconds(15)
    while ContinuousClock.now < deadline {
      if let data = try? Data(contentsOf: file), condition(data) { return }
      try await Task.sleep(for: .milliseconds(100))
    }
    let text = (try? String(contentsOf: file, encoding: .utf8)) ?? "no file"
    Issue.record("The store file did not reach the expected state: \(text)")
  }
}

/// A sidecar of a built app with its control channel.
private struct RunningSidecar {
  let process: SidecarProcess
  let channel: ControlChannel

  static func start(dataDirectory: URL) async throws -> RunningSidecar {
    let app = try #require(sidecarApp)
    var environment = ProcessInfo.processInfo.environment
    // The directory keeps the sidecar away from the settings of an installed Freelens.
    environment["FREELENS_INTEGRATION_TESTING_DIR"] = dataDirectory.path(percentEncoded: false)
    let configuration = SidecarLaunchConfiguration(
      executableURL: URL(filePath: app).appending(path: "Contents/MacOS/Electron"),
      environment: environment, handshakeTimeout: .seconds(90), terminationGracePeriod: .seconds(10))
    let (process, handshake) = try await SidecarProcess.launch(configuration)
    let transport = try await URLSessionControlTransport.connect(to: handshake)
    let channel = try await ControlChannel.open(transport: transport, client: .init(name: "FreelensTests", version: "0"))
    return RunningSidecar(process: process, channel: channel)
  }

  func stop() async {
    await channel.close()
    process.terminate()
    _ = await process.waitForExit()
  }
}
