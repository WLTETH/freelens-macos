/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import AppKit
import Foundation
import SwiftUI
import Testing

@testable import DesignSystem

/// Renders the components in light, dark, increased-contrast and reduced-transparency appearances.
///
/// The notifications are not here: they sit on glass, which the window server draws, so an
/// offscreen render shows nothing of them. Their preview shows them.
///
/// Each render must produce an image. With `FREELENS_SNAPSHOT_DIR` set, the images are also written
/// there as PNG files, for review.
@MainActor @Suite struct SnapshotTests {
  enum Mode: String, CaseIterable {
    case light
    case dark
    case increasedContrast = "increased-contrast"
    case increasedContrastDark = "increased-contrast-dark"
    case reducedTransparency = "reduced-transparency"

    var appearance: NSAppearance? {
      NSAppearance(named: self == .dark || self == .increasedContrastDark ? .darkAqua : .aqua)
    }

    var contrast: ColorSchemeContrast {
      self == .increasedContrast || self == .increasedContrastDark ? .increased : .standard
    }

    var reducesTransparency: Bool { self == .reducedTransparency }
  }

  static let components: [(name: String, size: CGSize, view: @MainActor () -> AnyView)] = [
    ("badges", CGSize(width: 520, height: 160), { AnyView(BadgesSample()) }),
    ("status-bricks", CGSize(width: 260, height: 420), { AnyView(BricksSample()) }),
    ("detail-panel", CGSize(width: 520, height: 460), { AnyView(DetailSample()) }),
    ("confirm-dialog", CGSize(width: 460, height: 160), { AnyView(ConfirmSample()) }),
    ("list-layout", CGSize(width: 1100, height: 420), { AnyView(ListSample()) }),
    ("list-layout-empty", CGSize(width: 700, height: 300), { AnyView(ListSample(items: [], search: "zzz")) }),
  ]

  @Test(arguments: Mode.allCases)
  func rendersComponents(mode: Mode) async throws {
    let directory = ProcessInfo.processInfo.environment["FREELENS_SNAPSHOT_DIR"].map { URL(filePath: $0) }
    for component in Self.components {
      let image = try await render(component.view(), size: component.size, mode: mode)
      #expect(image.count > 0, "\(component.name) rendered no image in \(mode.rawValue)")
      if let directory {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try image.write(to: directory.appending(path: "\(component.name)-\(mode.rawValue).png"))
      }
    }
  }

  func render(_ view: AnyView, size: CGSize, mode: Mode) async throws -> Data {
    let root = view
      .environment(\._colorSchemeContrast, mode.contrast)
      .environment(\._accessibilityReduceTransparency, mode.reducesTransparency)
      .frame(width: size.width, height: size.height)
      .background(Color(nsColor: .windowBackgroundColor))
    let hosting = NSHostingView(rootView: root)
    hosting.frame = CGRect(origin: .zero, size: size)
    let window = NSWindow(
      contentRect: hosting.frame, styleMask: [.borderless], backing: .buffered, defer: false)
    window.appearance = mode.appearance
    window.contentView = hosting
    hosting.layoutSubtreeIfNeeded()
    // Let SwiftUI finish its updates without holding the main actor, which other tests use.
    try await Task.sleep(for: .milliseconds(200))
    hosting.layoutSubtreeIfNeeded()
    let bitmap = try #require(hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds))
    hosting.cacheDisplay(in: hosting.bounds, to: bitmap)
    return try #require(bitmap.representation(using: .png, properties: [:]))
  }
}

private struct BadgesSample: View {
  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack {
        Badge("app=nginx")
        Badge("tier=frontend", size: .small)
        Badge("flat value", isFlat: true)
        Badge("disabled").disabled(true)
      }
      Badge("kubectl.kubernetes.io/last-applied-configuration={\"apiVersion\":\"v1\",\"kind\":\"Pod\"}")
        .frame(maxWidth: 300, alignment: .leading)
      HStack {
        BooleanBadge(true)
        BooleanBadge(false)
        BooleanBadge(nil)
      }
    }
    .padding()
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
  }
}

private struct BricksSample: View {
  var body: some View {
    Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 6) {
      ForEach(BrickState.allCases, id: \.self) { state in
        GridRow {
          StatusBrick(state, label: state.rawValue)
          Text(state.rawValue)
        }
      }
    }
    .padding()
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
  }
}

private struct DetailSample: View {
  var body: some View {
    DetailPanel(title: "Pod: nginx-7c5d", onClose: {}) {
      DetailRow("Created", value: "3h ago (2026-12-12T14:02:11Z)")
      DetailRow("Name", value: "nginx-7c5d")
      DetailRow("Namespace", value: "default")
      DetailLabelsRow("Labels", labels: ["app=nginx", "pod-template-hash=7c5d", "tier=frontend"])
      DetailRow("Status") {
        HStack(spacing: 8) {
          StatusBrick(.running, label: "nginx: running")
          StatusBrick(.waiting, label: "sidecar: waiting")
          Text("Running").foregroundStyle(StatusTone.ok.text)
        }
      }
      DetailRow("Node", value: nil)
      DetailSectionTitle("Containers")
      DetailDisclosureRow("Arguments") { Text("--port=8080") }
    }
  }
}

private struct ConfirmSample: View {
  @State var presenter = ConfirmPresenter()

  var body: some View {
    ConfirmDialog(
      request: ConfirmRequest(
        message: DeletableObject(kind: "Pod", namespace: "default", name: "nginx-7c5d")
          .deleteMessage(mode: .delete, clusterName: "kind-dev"),
        labelOk: "Delete", okRole: .destructive),
      presenter: presenter)
  }
}

private struct ListSample: View {
  var items = SamplePod.all
  @State var search = ""

  init(items: [SamplePod] = SamplePod.all, search: String = "") {
    self.items = items
    _search = State(initialValue: search)
  }

  var body: some View {
    NavigationStack {
      ListLayoutPreview(search: search, items: items)
    }
  }
}

