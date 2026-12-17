/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation
import Testing

@testable import DesignSystem

@Suite struct HiddenColumnsTests {
  @Test func nothingIsHiddenWithoutChoice() {
    #expect(!HiddenColumns().isHidden(tableId: "pods", columns: ["age"]))
  }

  @Test func togglesColumns() {
    var hidden = HiddenColumns()
    hidden.toggle(tableId: "pods", column: "age")
    #expect(hidden.isHidden(tableId: "pods", columns: ["age"]))
    #expect(!hidden.isHidden(tableId: "nodes", columns: ["age"]))
    hidden.toggle(tableId: "pods", column: "age")
    #expect(!hidden.isHidden(tableId: "pods", columns: ["age"]))
  }

  @Test func hidesColumnWithTheColumnItShowsWith() {
    let hidden = HiddenColumns(["pods": ["qos"]])
    #expect(hidden.isHidden(tableId: "pods", columns: ["qos-icon", "qos"]))
    #expect(!hidden.isHidden(tableId: "pods", columns: ["age", nil]))
  }

  @Test func appliesDefaultsOnlyWithoutChoice() {
    var hidden = HiddenColumns()
    hidden.applyDefaults(tableId: "pods", hidden: ["node"])
    #expect(hidden.isHidden(tableId: "pods", columns: ["node"]))
    hidden.toggle(tableId: "pods", column: "node")
    hidden.applyDefaults(tableId: "pods", hidden: ["node"])
    #expect(!hidden.isHidden(tableId: "pods", columns: ["node"]))
  }

  @Test func encodesAsStoredPreferenceWithoutEmptyLists() throws {
    let hidden = HiddenColumns(["pods": ["node", "age"], "nodes": []])
    let json = String(decoding: try JSONEncoder().encode(hidden), as: UTF8.self)
    #expect(json == #"[["pods",["age","node"]]]"#)
  }

  @Test func decodesStoredPreference() throws {
    let hidden = try JSONDecoder().decode(HiddenColumns.self, from: Data(#"[["pods",["node"]],["nodes",["age"]]]"#.utf8))
    #expect(hidden == HiddenColumns(["pods": ["node"], "nodes": ["age"]]))
  }
}

@Suite struct RemoveMessageTests {
  @Test func asksForOneItem() {
    let message = RemoveMessage.make(names: ["nginx"])
    #expect(String(message.characters) == "Remove item nginx?")
    #expect(boldParts(message) == ["nginx"])
  }

  @Test func asksForSeveralItems() {
    let message = RemoveMessage.make(names: ["a", "b", "c"])
    #expect(String(message.characters) == "Remove 3 items a, b, c?")
    #expect(boldParts(message) == ["3", "a, b, c"])
  }

  @Test func namesFiveItemsAndCountsTheRest() {
    let message = RemoveMessage.make(names: ["a", "b", "c", "d", "e", "f", "g"])
    #expect(String(message.characters) == "Remove 7 items a, b, c, d, e, and 2 more?")
    #expect(boldParts(message) == ["7", "a, b, c, d, e", "2"])
  }

  func boldParts(_ message: AttributedString) -> [String] {
    message.runs
      .filter { $0.inlinePresentationIntent == .stronglyEmphasized }
      .map { String(message[$0.range].characters) }
  }
}
