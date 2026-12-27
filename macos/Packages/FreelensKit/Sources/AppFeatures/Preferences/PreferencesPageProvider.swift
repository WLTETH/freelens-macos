/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import SwiftUI

/// Opens the Settings window for the preferences route (`/preferences/<tab>`), which the
/// hotbar, the menus and the deep links navigate to.
///
/// The Electron app shows the preferences as a page of the main window, and closing them goes
/// back to the page before (`close-preferences.injectable.ts`). The native app shows them in the
/// Settings window, so the main window goes back at once and keeps its page.
@MainActor
public struct PreferencesPageProvider: ShellPageProvider {
  let preferences: PreferencesModel

  public init(preferences: PreferencesModel) {
    self.preferences = preferences
  }

  public func content(for route: ShellRoute, model: ShellModel) -> AnyView? {
    guard case .preferences(let tab) = route else { return nil }
    return AnyView(OpenSettings(preferences: preferences, navigator: model.navigator, tab: tab))
  }
}

private struct OpenSettings: View {
  let preferences: PreferencesModel
  let navigator: Navigator
  let tab: String?
  @Environment(\.openSettings) private var openSettings

  var body: some View {
    Color.clear
      .task {
        preferences.selectedTab = PreferenceTabID(rawValue: tab ?? PreferenceTabID.app.rawValue)
        openSettings()
        if navigator.canGoBack {
          navigator.goBack()
        } else {
          navigator.navigate(to: .home)
        }
      }
  }
}
