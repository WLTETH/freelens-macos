/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import AppKit
import DesignSystem
import Observation
import SwiftUI
import os

/// What the kubeconfig dialog shows, as `KubeconfigDialogData`.
public struct KubeconfigDialogData: Identifiable {
  public let id = UUID()
  public var title: String?
  public var config: String
}

/// Opens the kubeconfig dialog, as `openKubeconfigDialog`: it loads the kubeconfig first, and
/// shows an error notification instead of the dialog when the load fails.
@MainActor
@Observable
public final class KubeconfigDialogPresenter {
  public var data: KubeconfigDialogData?
  @ObservationIgnored let notifications: NotificationStore
  private static let logger = Logger(subsystem: "app.freelens", category: "KubeconfigDialog")

  init(notifications: NotificationStore) {
    self.notifications = notifications
  }

  public func open(title: String? = nil, loader: @escaping @MainActor () async throws -> String) {
    Task {
      do {
        let config = try await loader()
        data = KubeconfigDialogData(title: title, config: config)
      } catch {
        notifications.showError("Failed to retrieve config for dialog: \(error)")
        Self.logger.warning("Failed to retrieve config for dialog: \(String(describing: error), privacy: .public)")
      }
    }
  }

  public func close() {
    data = nil
  }
}

struct KubeconfigDialogHost: View {
  @Bindable var presenter: KubeconfigDialogPresenter

  var body: some View {
    Color.clear
      .sheet(item: $presenter.data) { data in
        KubeconfigDialog(data: data, presenter: presenter)
      }
  }
}

/// A kubeconfig, read only, with Copy to clipboard, Download file and Close.
struct KubeconfigDialog: View {
  let data: KubeconfigDialogData
  let presenter: KubeconfigDialogPresenter

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      Text(data.title ?? "Kubeconfig File")
        .font(.headline)
      PlainTextEditor(text: .constant(data.config), isEditable: false, accessibilityLabel: "Kubeconfig")
        .frame(minWidth: 560, minHeight: 360)
        .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.separator))
      HStack(spacing: 8) {
        Button("Copy to clipboard", systemImage: "doc.on.clipboard", action: copy)
        Button("Download file", systemImage: "square.and.arrow.down", action: download)
        Spacer()
        Button("Close") { presenter.close() }
          .keyboardShortcut(.cancelAction)
      }
    }
    .padding(20)
  }

  private func copy() {
    NSPasteboard.general.clearContents()
    if NSPasteboard.general.setString(data.config, forType: .string) {
      presenter.notifications.showSuccess("Config copied to clipboard")
    } else {
      presenter.notifications.showError("Failed to copy config to clipboard")
    }
  }

  /// Saves the kubeconfig as `config`, as `saveFileDialog` does.
  private func download() {
    let panel = NSSavePanel()
    panel.nameFieldStringValue = "config"
    let config = data.config
    panel.begin { [notifications = presenter.notifications] response in
      guard response == .OK, let url = panel.url else { return }
      do {
        try Data(config.utf8).write(to: url)
      } catch {
        notifications.showError("Failed to save config: \(error)")
      }
    }
  }
}
