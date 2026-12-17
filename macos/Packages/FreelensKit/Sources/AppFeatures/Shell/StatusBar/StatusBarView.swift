/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import DesignSystem
import SwiftUI

/// The bar at the bottom of the window with the items of extensions on both sides. It takes the
/// warning or error color when an extension sets that status.
struct StatusBarView: View {
  let model: ShellModel

  var body: some View {
    let sides = StatusBarLayout.sides(of: model.statusBarItems)
    HStack(spacing: 0) {
      ForEach(sides.left) { item in
        item.content().padding(.horizontal, 8)
      }
      Spacer(minLength: 8)
      ForEach(sides.right) { item in
        item.content().padding(.horizontal, 8)
      }
    }
    .font(.caption)
    .padding(.horizontal, 4)
    .frame(height: 22)
    .frame(maxWidth: .infinity)
    .background { background }
    .overlay(alignment: .top) { Divider() }
    .accessibilityElement(children: .contain)
    .accessibilityLabel("Status bar")
    .accessibilityValue(statusDescription)
  }

  @ViewBuilder private var background: some View {
    switch model.statusBarStatus {
    case .default: Rectangle().fill(.background)
    case .warning: Rectangle().fill(.background).overlay(StatusTone.warning.fill.opacity(0.3))
    case .error: Rectangle().fill(.background).overlay(StatusTone.error.fill.opacity(0.3))
    }
  }

  private var statusDescription: String {
    switch model.statusBarStatus {
    case .default: ""
    case .warning: "Warning"
    case .error: "Error"
    }
  }
}
