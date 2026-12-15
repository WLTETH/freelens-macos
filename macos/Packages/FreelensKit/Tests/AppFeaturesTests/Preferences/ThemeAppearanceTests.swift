/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import AppKit
import Foundation
import SidecarClient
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
