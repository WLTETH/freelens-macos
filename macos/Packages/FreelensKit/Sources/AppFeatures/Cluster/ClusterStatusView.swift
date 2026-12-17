/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import DesignSystem
import SwiftUI

/// What the window shows in place of a cluster that is not ready: its name and a spinner while it
/// connects, or the errors and a way to connect again (`ClusterStatus`).
struct ClusterStatusView: View {
  let frame: ClusterFrameModel
  let clusterId: String

  var body: some View {
    let output = frame.connectionOutput[clusterId] ?? []
    let hasProblems = frame.hasErrorsOrWarnings(clusterId)
    let isReconnecting = frame.reconnecting.contains(clusterId)

    VStack(spacing: 16) {
      Text(frame.name(of: clusterId))
        .font(.title.weight(.semibold))
        .multilineTextAlignment(.center)

      if hasProblems {
        Image(systemName: "icloud.slash")
          .font(.system(size: 60))
          .foregroundStyle(StatusTone.error.fill)
          .accessibilityLabel("Not connected")
      } else {
        ProgressView().controlSize(.large)
        Text(isReconnecting ? "Reconnecting…" : "Connecting…")
          .foregroundStyle(.secondary)
      }

      if !output.isEmpty {
        ScrollView {
          VStack(alignment: .leading, spacing: 8) {
            ForEach(output) { update in
              Text(update.message.trimmingCharacters(in: .whitespacesAndNewlines))
                .foregroundStyle(color(of: update.level))
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
          }
          .padding(.horizontal, 4)
        }
        .frame(maxWidth: 640, maxHeight: 280)
        .fixedSize(horizontal: false, vertical: true)
      }

      if hasProblems && !isReconnecting {
        Button("Reconnect") {
          Task { await frame.reconnect(clusterId) }
        }
        .buttonStyle(.borderedProminent)
        .keyboardShortcut(.defaultAction)

        Button("Manage Proxy Settings") {
          frame.openEntitySettings(clusterId, "proxy")
        }
        .buttonStyle(.link)
      }
    }
    .padding(24)
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .accessibilityElement(children: .contain)
  }

  private func color(of level: ClusterConnectionUpdate.Level) -> Color {
    switch level {
    case .error: StatusTone.error.text
    case .warning: StatusTone.warning.text
    case .info: .primary
    }
  }
}
