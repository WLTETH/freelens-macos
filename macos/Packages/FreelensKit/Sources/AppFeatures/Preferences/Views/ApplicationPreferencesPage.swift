/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import SwiftUI

/// The App tab (`preference-items/application`).
struct ApplicationPreferencesPage: View {
  let model: PreferencesModel
  @State private var sidebarOrderWasReset = false

  var body: some View {
    PreferencePage {
      PreferenceSection(title: "Start-up") {
        Toggle("Automatically start Freelens on login", isOn: model.binding(\.openAtLogin, PreferenceChange.openAtLogin))
      }
      PreferenceSection(title: "Auto-Hide Hotbar") {
        Toggle("Automatically hide Hotbar", isOn: model.binding(\.hotbarAutoHide, PreferenceChange.hotbarAutoHide))
      }
      PreferenceSection(title: "Menu-bar Settings") {
        Toggle("Show tray icon in the menu bar", isOn: model.binding(\.showTrayIcon, PreferenceChange.showTrayIcon))
      }
      PreferenceSection(title: "Sidebar menu order") {
        LabeledContent("Reset sidebar menu order to the original settings") {
          Button("Reset") {
            model.change(.resetClusterPageMenuOrder)
            model.notifications.showSuccess("Sidebar menu order has been restored to the original state")
            sidebarOrderWasReset = true
          }
          .disabled(sidebarOrderWasReset)
        }
      }
      PreferenceSection(title: "Locale Timezone") {
        Picker("Locale Timezone", selection: model.binding(\.localeTimezone, PreferenceChange.localeTimezone)) {
          ForEach(Timezones.options(including: model.preferences.localeTimezone), id: \.self) { zone in
            Text(Timezones.label(zone)).tag(zone)
          }
        }
        .labelsHidden()
      }
    }
  }
}

/// The time zones the Timezone preference offers (`getAvailableTimezones`).
enum Timezones {
  static let all: [String] = {
    let zones = TimeZone.knownTimeZoneIdentifiers
    return zones.contains("UTC") ? zones : ["UTC"] + zones
  }()

  /// The zones, with `stored` first when it is not one of them, such as a legacy alias, so that the
  /// choice does not look empty.
  static func options(including stored: String) -> [String] {
    all.contains(stored) ? all : [stored] + all
  }

  /// The name of a zone, with its first underscore as a space, as the Electron list shows it.
  static func label(_ zone: String) -> String {
    zone.replacing("_", with: " ", maxReplacements: 1)
  }
}
