/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import AppKit
import Foundation
import SidecarClient
import SwiftUI
import Testing

@testable import AppFeatures

/// Where the snapshot test writes its images, from `FREELENS_SNAPSHOT_DIR`.
private let snapshotDirectory = ProcessInfo.processInfo.environment["FREELENS_SNAPSHOT_DIR"].map {
  URL(filePath: $0, directoryHint: .isDirectory)
}

/// Renders each tab of the preferences in light, dark and increased-contrast appearances, and
/// writes the images to `FREELENS_SNAPSHOT_DIR` as PNG files, for review. The renders hold the
/// main actor for tens of seconds, which makes the time limits of other main-actor tests run out,
/// so the suite runs only when that directory is set.
@MainActor
@Suite(.enabled(if: snapshotDirectory != nil, "Set FREELENS_SNAPSHOT_DIR to render the preferences"))
struct PreferencesSnapshotTests {
  enum Mode: String, CaseIterable {
    case light, dark
    case increasedContrast = "increased-contrast"

    var appearance: NSAppearance? { NSAppearance(named: self == .dark ? .darkAqua : .aqua) }
    var contrast: ColorSchemeContrast { self == .increasedContrast ? .increased : .standard }
  }

  static let tabs: [PreferenceTabID] = [
    .app, .personalization, .proxy, .kubernetes, .editor, .terminal, .marketplace,
  ]

  @Test(arguments: Mode.allCases)
  func rendersEachTab(mode: Mode) async throws {
    let messaging = FakeMessaging()
    messaging.answer(
      "core-persistent-storage-state lens-user-store",
      with: [
        "callWasSuccessful": true,
        "response": ["preferences": ["httpsProxy": "http://proxy.example:8080", "accentColorDark": "#7c4dff"]],
      ])
    messaging.answer(
      "get-helm-active-list-repositories ",
      with: ["callWasSuccessful": true, "response": [["name": "bitnami", "url": "https://charts.bitnami.com/bitnami"]]])
    messaging.answer("path-kind /Users/u/.kube", with: ["kind": "directory"])
    messaging.answer("look-up-terminal-shell ", with: ["shell": "/bin/zsh", "path": "/bin/zsh"])
    let model = PreferencesModel(defaults: testDefaults)
    await model.connect(to: messaging)

    let directory = try #require(snapshotDirectory)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    for tab in Self.tabs {
      model.selectedTab = tab
      let image = try await render(PreferencesView(model: model), mode: mode)
      #expect(image.count > 0, "\(tab.rawValue) rendered no image in \(mode.rawValue)")
      try image.write(to: directory.appending(path: "preferences-\(tab.rawValue)-\(mode.rawValue).png"))
    }
  }

  func render(_ view: some View, mode: Mode) async throws -> Data {
    let size = CGSize(width: 820, height: 900)
    let root = view
      .environment(\._colorSchemeContrast, mode.contrast)
      .frame(width: size.width, height: size.height)
      .background(Color(nsColor: .windowBackgroundColor))
    let hosting = NSHostingView(rootView: root)
    hosting.frame = CGRect(origin: .zero, size: size)
    let window = NSWindow(contentRect: hosting.frame, styleMask: [.borderless], backing: .buffered, defer: false)
    window.appearance = mode.appearance
    window.contentView = hosting
    hosting.layoutSubtreeIfNeeded()
    // Let SwiftUI run the tasks of the page, which ask the fake sidecar.
    try await Task.sleep(for: .milliseconds(300))
    hosting.layoutSubtreeIfNeeded()
    let bitmap = try #require(hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds))
    hosting.cacheDisplay(in: hosting.bounds, to: bitmap)
    return try #require(bitmap.representation(using: .png, properties: [:]))
  }
}
