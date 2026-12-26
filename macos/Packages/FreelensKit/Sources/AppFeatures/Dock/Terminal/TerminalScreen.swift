/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import DesignSystem
import SidecarClient
import SwiftUI

/// The terminal of a tab, with the colors and the font of the preferences.
struct TerminalScreen: View {
  let clusterId: String?
  let tabId: String
  var stored: [String: JSONValue] = [:]
  let center: DockCenter
  @Environment(\.colorScheme) private var colorScheme
  @State private var session: TerminalSession?

  var body: some View {
    Group {
      if let session {
        TerminalHost(session: session, appearance: appearance)
      } else {
        Color.clear
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .onAppear {
      TerminalThemes.shared.follow(center.shell)
      session = TerminalSessions.shared.session(clusterId: clusterId, tabId: tabId, stored: stored, center: center)
    }
    .accessibilityElement(children: .contain)
    .accessibilityLabel("Terminal")
  }

  private var appearance: TerminalAppearance {
    var stored: [String: JSONValue] = [:]
    if case .object(let preferences)? = center.resources?.userStore.state?["preferences"] { stored = preferences }
    return TerminalAppearance(
      preferences: UserPreferences(stored: stored, defaults: .system), imported: TerminalThemes.shared.imported,
      isDark: colorScheme == .dark)
  }
}
