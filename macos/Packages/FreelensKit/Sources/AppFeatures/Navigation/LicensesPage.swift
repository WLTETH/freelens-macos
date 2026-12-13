/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Observation
import SidecarClient
import SwiftUI

/// The text of the Licenses page, which the sidecar reads from the license manifest of the
/// application. The request goes to the channel `license-content`, as in the Electron renderer.
@MainActor
@Observable
public final class LicensesModel {
  public private(set) var content = "Loading..."
  @ObservationIgnored private var task: Task<Void, Never>?

  public init() {}

  /// Loads the text from the sidecar.
  public func load(from messaging: any ShellMessaging) {
    task?.cancel()
    task = Task { [weak self] in
      let text: String
      do {
        let answer = try await messaging.request("license-content", payload: .null)
        text = answer["response"]?.stringValue ?? "Error loading license file: \(answer["error"]?.stringValue ?? "no answer")"
      } catch {
        text = "Error loading license file: \(error)"
      }
      self?.content = text
    }
  }

  public func cancel() {
    task?.cancel()
    task = nil
  }
}

/// The Licenses page. It has a Close button, which opens the catalog as the Electron page does.
struct LicensesView: View {
  let model: LicensesModel
  let close: () -> Void

  var body: some View {
    ScrollView {
      Text(model.content)
        .font(.system(size: 12, design: .monospaced))
        .lineSpacing(4)
        .textSelection(.enabled)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(20)
    }
    .overlay(alignment: .topTrailing) {
      Button(action: close) {
        Label("Close", systemImage: "xmark")
          .labelStyle(.iconOnly)
      }
      .buttonStyle(.glass)
      .keyboardShortcut(.cancelAction)
      .help("Close")
      .padding(12)
    }
    .accessibilityLabel("Licenses")
  }
}

/// Shows the Licenses page.
@MainActor
struct LicensesPageProvider: ShellPageProvider {
  let licenses: LicensesModel

  func content(for route: ShellRoute, model: ShellModel) -> AnyView? {
    guard route == .licenses else { return nil }
    return AnyView(LicensesView(model: licenses) { model.navigator.navigate(to: .catalog()) })
  }
}
