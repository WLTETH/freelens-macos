/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import DesignSystem
import SwiftUI

/// The tab of a drain: a `terminal` tab with `nodeDrain`, as the Electron app stores it.
@MainActor
enum NodeDrainDockTab {
  static func kind(drains: NodeDrains = .shared) -> DockTabKind {
    DockTabKind(
      kind: "terminal", systemImage: "terminal", matches: { $0.extra["nodeDrain"] != nil },
      content: { tab, _ in NodeDrainView(tab: tab, drains: drains) },
      onClose: { tab, _ in drains.tabClosed(tab.id) },
      onDisconnect: { drains.clusterDisconnected($0) },
      install: { drains.docks = $0 })
  }
}

/// What kubectl would print, and Stop. A tab of an earlier run of the app says that its drain ended.
struct NodeDrainView: View {
  let tab: DockTab
  let drains: NodeDrains

  var body: some View {
    if let session = drains.session(tabId: tab.id) {
      progress(session)
    } else {
      let node = tab.extra["nodeDrain"]?["node"]?.stringValue ?? ""
      ContentUnavailableView(
        "This drain of \(node) has ended.", systemImage: "terminal",
        description: Text("Drain the node again from its menu."))
    }
  }

  private func progress(_ session: NodeDrainSession) -> some View {
    VStack(alignment: .leading, spacing: 0) {
      HStack {
        statusLabel(session.state)
        Spacer()
        if session.isRunning {
          Button("Stop draining") { session.stop() }
            .controlSize(.small)
        }
      }
      .padding(8)
      Divider()
      ScrollViewReader { proxy in
        ScrollView {
          LazyVStack(alignment: .leading, spacing: 2) {
            ForEach(Array(session.lines.enumerated()), id: \.offset) { index, line in
              Text(line.text)
                .font(.system(.body, design: .monospaced))
                .foregroundStyle(line.isError ? AnyShapeStyle(StatusTone.error.text) : AnyShapeStyle(.primary))
                .frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled)
                .id(index)
            }
          }
          .padding(8)
        }
        .onChange(of: session.lines.count, initial: true) {
          proxy.scrollTo(session.lines.count - 1, anchor: .bottom)
        }
      }
      .accessibilityLabel("Output of the drain")
    }
  }

  @ViewBuilder
  private func statusLabel(_ state: NodeDrainSession.State) -> some View {
    switch state {
    case .running:
      HStack(spacing: 6) {
        ProgressView().controlSize(.small)
        Text("Draining")
      }
    case .drained:
      Label("Drained", systemImage: "checkmark.circle")
        .foregroundStyle(StatusTone.success.text)
    case .stopped:
      Label("Stopped", systemImage: "stop.circle")
    case .failed:
      Label("Failed", systemImage: "exclamationmark.triangle")
        .foregroundStyle(StatusTone.error.text)
    }
  }
}
