/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import AppKit
import Foundation
import SidecarClient
import SwiftUI
import Testing

@testable import AppFeatures

@MainActor
@Suite struct ThemeAppearanceTests {
  @Test func eachVariantHasItsAppearance() {
    #expect(ThemeAppearance.appearance(for: .system) == nil)
    #expect(ThemeAppearance.appearance(for: .dark)?.name == .darkAqua)
    #expect(ThemeAppearance.appearance(for: .light)?.name == .aqua)
  }

  @Test func theVariantOfTheLastRunSurvives() throws {
    let suite = "ThemeAppearanceTests-\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    #expect(ThemeAppearance.stored(in: defaults) == .system)
    ThemeAppearance.store(.light, in: defaults)
    #expect(ThemeAppearance.stored(in: defaults) == .light)
    defaults.set("nonsense", forKey: ThemeAppearance.defaultsKey)
    #expect(ThemeAppearance.stored(in: defaults) == .system)
  }

  @Test func theModelPublishesTheVariantOnLoadAndOnEachChange() async {
    let messaging = FakeMessaging()
    messaging.answer(
      "core-persistent-storage-state lens-user-store",
      with: ["callWasSuccessful": true, "response": ["preferences": ["themeVariant": "dark"]]])
    let model = PreferencesModel(defaults: testDefaults)
    var published: [ThemeVariant] = []
    model.onThemeVariantChange = { published.append($0) }
    await model.connect(to: messaging)
    #expect(published == [.dark])
    model.change(.themeVariant(.light))
    model.change(.themeVariant(.light))
    model.change(.themeVariant(.system))
    #expect(published == [.dark, .light, .system])
  }
}

@MainActor
@Suite struct ThemeAccentTests {
  func model(_ preferences: JSONValue) async -> PreferencesModel {
    let messaging = FakeMessaging()
    messaging.answer(
      "core-persistent-storage-state lens-user-store",
      with: ["callWasSuccessful": true, "response": ["preferences": preferences]])
    let model = PreferencesModel(defaults: testDefaults)
    await model.connect(to: messaging)
    return model
  }

  @Test func theChoiceOfAVariantWinsAndTheOtherKeepsTheAccentOfTheTheme() async {
    let model = await model(["accentColorDark": "#ff0000", "accentColorLight": "#00ff00"])
    #expect(model.accentColor(isDark: true) == "#ff0000")
    #expect(model.accentColor(isDark: false) == "#00ff00")
    model.change(.accentColorDark(nil))
    #expect(model.accentColor(isDark: true) == model.themes.theme(named: model.preferences.theme).colors(for: .dark)?.primary)
    #expect(model.accentColor(isDark: false) == "#00ff00")
  }
}

@Suite struct AvatarAccentTests {
  @Test func anAvatarOfThePrimaryColorTakesTheTint() {
    let style = EntityAvatarStyle.background(named: "var(--primary)", hasImage: false, seed: "x")
    let hex = EntityAvatarStyle.background(named: "#ff0000", hasImage: false, seed: "x")
    #expect(String(describing: style).contains("Tint"))
    #expect(!String(describing: hex).contains("Tint"))
  }
}
