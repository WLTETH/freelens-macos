/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Testing

@testable import DesignSystem

@Suite struct DetailToggleTests {
  /// A click on a row that is not selected: the selection changes with the mouse down, then the
  /// row reports the click.
  func clickNewRow(_ toggle: inout DetailToggle<String>, _ id: String) {
    toggle.selectionChanged(to: [id], isMouseDown: true)
    toggle.rowClicked(id)
  }

  @Test func clickOnARowOpensItsDetails() {
    var toggle = DetailToggle<String>()
    clickNewRow(&toggle, "a")
    #expect(toggle.detail == "a")
  }

  @Test func secondClickOnTheOpenRowClosesTheDetails() {
    var toggle = DetailToggle<String>()
    clickNewRow(&toggle, "a")
    toggle.rowClicked("a")
    #expect(toggle.detail == nil)
    toggle.rowClicked("a")
    #expect(toggle.detail == "a")
  }

  @Test func clickOnAnotherRowShowsItsDetails() {
    var toggle = DetailToggle<String>()
    clickNewRow(&toggle, "a")
    clickNewRow(&toggle, "b")
    #expect(toggle.detail == "b")
  }

  @Test func keyboardMoveOpensDetailsAndAClickThenClosesThem() {
    var toggle = DetailToggle<String>()
    toggle.selectionChanged(to: ["a"], isMouseDown: false)
    #expect(toggle.detail == "a")
    toggle.rowClicked("a")
    #expect(toggle.detail == nil)
  }

  @Test func closingClearsASingleSelectionSoTheSameRowOpensAgain() {
    #expect(DetailToggle<String>.selectionAfterClosing(["a"]).isEmpty)
    #expect(DetailToggle<String>.selectionAfterClosing(["a", "b"]) == ["a", "b"])
    var toggle = DetailToggle<String>()
    clickNewRow(&toggle, "a")
    toggle.setDetail(nil)
    toggle.selectionChanged(to: [], isMouseDown: false)
    clickNewRow(&toggle, "a")
    #expect(toggle.detail == "a")
  }

  @Test func multipleSelectionKeepsTheOpenDetails() {
    var toggle = DetailToggle<String>()
    clickNewRow(&toggle, "a")
    toggle.selectionChanged(to: ["a", "b"], isMouseDown: true)
    toggle.rowClicked("b", extendsSelection: true)
    #expect(toggle.detail == "a")
  }
}
