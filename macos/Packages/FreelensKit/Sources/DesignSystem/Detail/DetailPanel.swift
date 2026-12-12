/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import AppKit
import SwiftUI

/// The detail panel of the selected object, shown at the trailing edge of the window.
///
/// The title heads the content with a button that copies the object name. The actions and the
/// close button sit in the toolbar of the panel, so they float on glass above the content. Escape
/// closes the panel, also while the focus is in the list. The user can resize it, and `.detailPanel` keeps the width.
public struct DetailPanel<Content: View>: View {
  let title: String
  let actions: [ObjectMenuItem]
  let onClose: () -> Void
  let content: Content

  public init(
    title: String, actions: [ObjectMenuItem] = [], onClose: @escaping () -> Void,
    @ViewBuilder content: () -> Content
  ) {
    self.title = title
    self.actions = actions
    self.onClose = onClose
    self.content = content()
  }

  /// The part of a title such as "Pod: nginx" that names the object, which the copy button copies.
  nonisolated public static func textToCopy(from title: String) -> String {
    guard let colon = title.firstIndex(of: ":") else {
      return title.trimmingCharacters(in: .whitespaces)
    }
    let name = title[title.index(after: colon)...]
    return (name.isEmpty ? title : String(name)).trimmingCharacters(in: .whitespaces)
  }

  public var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 0) {
        DetailTitle(title: title)
          .padding(.bottom, 8)
        content
      }
      .padding(.horizontal, 20)
      .padding(.vertical, 16)
      .frame(maxWidth: .infinity, alignment: .leading)
    }
    .onExitCommand(perform: onClose)
    .toolbar {
      ToolbarItemGroup(placement: .primaryAction) {
        ObjectMenu(items: actions, style: .toolbar)
      }
      ToolbarItem(placement: .primaryAction) {
        Button(action: onClose) {
          Label("Close", systemImage: "xmark")
        }
        .help("Close")
      }
    }
  }
}

struct DetailTitle: View {
  let title: String
  @State private var didCopy = false
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    HStack(alignment: .firstTextBaseline, spacing: 8) {
      Text(title)
        .font(.title3.weight(.semibold))
        .textSelection(.enabled)
        .accessibilityAddTraits(.isHeader)
      if !title.isEmpty {
        Button {
          NSPasteboard.general.clearContents()
          NSPasteboard.general.setString(DetailPanel<EmptyView>.textToCopy(from: title), forType: .string)
          didCopy = true
          AccessibilityNotification.Announcement("Copied").post()
        } label: {
          Label(didCopy ? "Copied" : "Copy", systemImage: didCopy ? "checkmark" : "doc.on.doc")
            .labelStyle(.iconOnly)
            .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
        }
        .buttonStyle(.borderless)
        .help(didCopy ? "Copied" : "Copy")
        .task(id: didCopy) {
          guard didCopy else { return }
          try? await Task.sleep(for: .seconds(3))
          didCopy = false
        }
      }
    }
  }
}

/// The width the detail panel opens with, until the user resizes it.
public let defaultDetailPanelWidth: Double = 725

extension View {
  /// Shows a detail panel at the trailing edge while `isPresented` is true. The panel keeps the
  /// width the user gives it in `widthKey`.
  public func detailPanel<Panel: View>(
    isPresented: Binding<Bool>, widthKey: String = "detailPanel.width",
    @ViewBuilder content: @escaping () -> Panel
  ) -> some View {
    modifier(DetailPanelModifier(isPresented: isPresented, widthKey: widthKey, panel: content))
  }
}

struct DetailPanelModifier<Panel: View>: ViewModifier {
  @Binding var isPresented: Bool
  let panel: () -> Panel
  @AppStorage private var width: Double

  init(isPresented: Binding<Bool>, widthKey: String, panel: @escaping () -> Panel) {
    _isPresented = isPresented
    self.panel = panel
    _width = AppStorage(wrappedValue: defaultDetailPanelWidth, widthKey)
  }

  func body(content: Content) -> some View {
    content
      // Escape closes the panel wherever the focus is in the window, as in the Electron app.
      .onExitCommand(perform: isPresented ? { isPresented = false } : nil)
      .inspector(isPresented: $isPresented) {
        panel()
          .inspectorColumnWidth(min: 300, ideal: width)
          .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { newWidth in
            if isPresented, newWidth >= 300 {
              width = Double(newWidth)
            }
          }
      }
  }
}

#Preview("Detail panel") {
  DetailPanel(title: "Pod: nginx-7c5d", onClose: {}) {
    DetailRow("Created", value: "3h ago (2026-12-12T14:02:11Z)")
    DetailRow("Name", value: "nginx-7c5d")
    DetailRow("Namespace", value: "default")
    DetailLabelsRow("Labels", labels: ["app=nginx", "pod-template-hash=7c5d", "tier=frontend"])
    DetailRow("Controlled By") { Text("ReplicaSet nginx-7c5d") }
    DetailRow("Status") {
      HStack(spacing: 8) {
        StatusBrick(.running, label: "nginx: running")
        StatusBrick(.waiting, label: "sidecar: waiting")
        Text("Running")
      }
    }
    DetailRow("Node", value: nil)
    DetailSectionTitle("Containers")
    DetailDisclosureRow("Arguments") {
      Text("--port=8080 --verbose").font(.body.monospaced())
    }
  }
  .frame(width: 520, height: 520)
}
