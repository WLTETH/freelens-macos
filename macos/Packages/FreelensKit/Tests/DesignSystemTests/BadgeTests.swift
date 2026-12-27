/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import AppKit
import SwiftUI
import Testing

@testable import DesignSystem

@Suite struct BadgeTests {
  @Test func booleanBadgeTextsAndTones() {
    #expect(BooleanBadge.text(for: true) == "True")
    #expect(BooleanBadge.text(for: false) == "False")
    #expect(BooleanBadge.text(for: nil) == "-")
    #expect(BooleanBadge.tone(for: true) == .success)
    #expect(BooleanBadge.tone(for: false) == .error)
    #expect(BooleanBadge.tone(for: nil) == .info)
  }

  @Test(arguments: [
    ("Running", BrickState.running), ("CrashLoopBackOff", .crashLoopBackOff), ("crash-loop-back-off", .crashLoopBackOff),
    ("ContainerCreating", .containerCreating), ("container-ephemeral", .containerEphemeral), ("terminated", .terminated),
    ("Whatever", .unknown),
  ])
  func readsStatusNames(name: String, state: BrickState) {
    #expect(BrickState(statusName: name) == state)
  }

  @Test func bricksKeepTheirSpecialShapes() {
    #expect(BrickState.restarted.shape == .filledWithRing(fill: .ok, ring: .warning))
    #expect(BrickState.terminated.shape == .outlined(.terminated))
    #expect(BrickState.failed.shape == .crossed(.error))
    #expect(BrickState.waiting.shape == .tinted(.warning))
    #expect(BrickState.unknown.shape == .filled(.vague))
  }
}

@Suite struct StatusToneTests {
  @Test func picksThemeValuePerAppearance() throws {
    let palette = StatusTone.ok.fillPalette
    #expect(palette.value(for: try #require(NSAppearance(named: .aqua))) == 0x399C3D)
    #expect(palette.value(for: try #require(NSAppearance(named: .darkAqua))) == 0x4CAF50)
    #expect(palette.value(for: NSAppearance.Name.accessibilityHighContrastAqua) == 0x005917)
    #expect(palette.value(for: NSAppearance.Name.accessibilityHighContrastDarkAqua) == 0x6BF27E)
  }

  /// `vague` is a background, never a text color. Colored text must meet WCAG AA (4.5:1) on the badge background in light and dark.
  @Test(arguments: StatusTone.allCases.filter { $0 != .vague })
  func textMeetsContrastOnBadge(tone: StatusTone) {
    let text = tone.textPalette
    let badge = StatusTone.vague.fillPalette
    #expect(contrast(text.light, badge.light) >= 4.5)
    #expect(contrast(text.dark, badge.dark) >= 4.5)
  }

  func luminance(_ rgb: UInt32) -> Double {
    func channel(_ value: UInt32) -> Double {
      let c = Double(value & 0xFF) / 255
      return c <= 0.03928 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
    }
    return 0.2126 * channel(rgb >> 16) + 0.7152 * channel(rgb >> 8) + 0.0722 * channel(rgb)
  }

  func contrast(_ first: UInt32, _ second: UInt32) -> Double {
    let (a, b) = (luminance(first), luminance(second))
    return (max(a, b) + 0.05) / (min(a, b) + 0.05)
  }
}

@MainActor @Suite struct DetailLabelsRowTests {
  @Test func leavesOutARowWithoutLabels() {
    #expect(!DetailLabelsRow("Labels", labels: []).isShown)
    #expect(DetailLabelsRow("Labels", labels: ["app=nginx"]).isShown)
  }
}

@Suite struct DetailPanelTests {
  @Test func copiesTheNameAfterTheKind() {
    #expect(DetailPanel<EmptyView>.textToCopy(from: "Pod: nginx") == "nginx")
    #expect(DetailPanel<EmptyView>.textToCopy(from: "Image: repo:tag") == "repo:tag")
    #expect(DetailPanel<EmptyView>.textToCopy(from: "nginx") == "nginx")
    #expect(DetailPanel<EmptyView>.textToCopy(from: "Pod:") == "Pod:")
  }
}
