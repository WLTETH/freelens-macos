/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import CoreGraphics
import Testing

@testable import DesignSystem

@Suite struct PanelWidthTrackerTests {
  func opened(total: CGFloat = 1400, panel: CGFloat = 725) -> PanelWidthTracker {
    var tracker = PanelWidthTracker()
    tracker.totalChanged(total)
    tracker.panelChanged(panel)
    _ = tracker.decide()
    return tracker
  }

  @Test func openingDoesNotSaveAWidth() {
    var tracker = PanelWidthTracker()
    tracker.totalChanged(1400)
    tracker.panelChanged(725)
    #expect(tracker.decide() == nil)
  }

  @Test func dragSavesTheWidth() {
    var tracker = opened()
    tracker.panelChanged(600)
    #expect(tracker.decide() == 600)
  }

  @Test(arguments: [true, false])
  func windowResizeDoesNotSaveTheWidth(totalFirst: Bool) {
    var tracker = opened()
    if totalFirst {
      tracker.totalChanged(900)
      tracker.panelChanged(500)
    } else {
      tracker.panelChanged(500)
      tracker.totalChanged(900)
    }
    #expect(tracker.decide() == nil)
    tracker.panelChanged(450)
    #expect(tracker.decide() == 450)
  }

  @Test func widthBelowTheMinimumIsNotSaved() {
    var tracker = opened()
    tracker.panelChanged(120)
    #expect(tracker.decide() == nil)
  }

  @Test func reopeningIsNotADrag() {
    var tracker = opened()
    tracker.reset()
    tracker.panelChanged(725)
    #expect(tracker.decide() == nil)
  }

  @Test func defaultWidthIsTheElectronDefault() {
    #expect(defaultDetailPanelWidth == 725)
  }
}
