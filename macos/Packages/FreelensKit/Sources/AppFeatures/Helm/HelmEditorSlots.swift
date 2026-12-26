/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation
import Observation
import SwiftUI

/// What the Helm pages leave to the dock, which the editors of the dock fill (the YAML editor and the
/// tabs of `createInstallChartTab` and `createUpgradeChartTab`). Until they do, install and upgrade
/// open in a sheet with a plain text editor.
@MainActor
@Observable
public final class HelmEditorSlots {
  public static let shared = HelmEditorSlots()

  /// The YAML editor of the values. It edits `text` and reports a YAML error through `onError`, or
  /// `nil` when the text is right again (`EditorPanel`). Without it the values are a plain text.
  public var valuesEditor: (@MainActor (_ text: Binding<String>, _ onError: @escaping (String?) -> Void) -> AnyView)?

  /// Opens the install of a chart in a dock tab. Show `HelmInstallView(model:)` in it, and call
  /// `model.close` when the tab closes. Without it the install opens in a sheet. A tab that draws its
  /// own button must keep it off while `model.canInstall` is false, and show `model.valuesError`: the
  /// values did not load, and an install of empty ones is not what the user sees.
  public var openInstall: (@MainActor (HelmInstallModel) -> Void)?

  /// Opens the upgrade of a release in a dock tab, as `openInstall` does for an install. The button
  /// follows `model.canUpgrade` and the tab shows `model.valuesError`.
  public var openUpgrade: (@MainActor (HelmUpgradeModel) -> Void)?

  public init() {}
}

/// The editor of the values of a release or a chart: the YAML editor of the dock, or a plain text
/// editor until there is one.
struct HelmValuesEditor: View {
  @Binding var text: String
  var onError: (String?) -> Void = { _ in }
  var slots: HelmEditorSlots = .shared

  var body: some View {
    if let editor = slots.valuesEditor {
      editor($text, onError)
    } else {
      TextEditor(text: $text)
        .font(.system(.body, design: .monospaced))
        .autocorrectionDisabled()
        .scrollContentBackground(.hidden)
        .padding(6)
        .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 6))
        .accessibilityLabel("Values")
    }
  }
}
