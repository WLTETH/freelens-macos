/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation
import Testing

@testable import AppFeatures

/// The cases of `packages/core/src/features/hotbar/storage/storage-technical.test.ts`.
@Suite struct HotbarTests {
  static func entity(_ uid: String) -> HotbarItem.Entity {
    HotbarItem.Entity(uid: uid, name: uid, source: "local")
  }

  /// The default hotbar: the welcome page and the catalog in the first two cells.
  static func defaultHotbar() -> Hotbar {
    var hotbar = Hotbar(id: "h1", name: "Default")
    hotbar.items[0] = HotbarItem(entity: entity("welcome-page-entity"))
    hotbar.items[1] = HotbarItem(entity: entity("catalog-entity"))
    return hotbar
  }

  func uids(_ hotbar: Hotbar) -> [String?] {
    hotbar.items.map { $0?.entity.uid }
  }

  @Test func hasTwelveEmptyCells() {
    let hotbar = Hotbar(name: "x")
    #expect(hotbar.items.count == defaultHotbarCells)
    #expect(hotbar.items.allSatisfy { $0 == nil })
  }

  @Test func movesAnItemToAnEmptyCell() throws {
    var hotbar = Self.defaultHotbar()
    hotbar.addEntity(Self.entity("some-test-id"))
    try hotbar.restack(from: 2, to: 5)
    #expect(hotbar.items[2] == nil)
    #expect(hotbar.items[5]?.entity.uid == "some-test-id")
  }

  @Test func movesItemsDown() throws {
    var hotbar = Self.defaultHotbar()
    for uid in ["some-test-id", "some-kind-id", "some-aws-id"] { hotbar.addEntity(Self.entity(uid)) }
    try hotbar.restack(from: 4, to: 0)
    #expect(
      Array(uids(hotbar).prefix(5)) == [
        "some-aws-id", "welcome-page-entity", "catalog-entity", "some-test-id", "some-kind-id",
      ])
    #expect(hotbar.items.count == defaultHotbarCells)
  }

  @Test func movesItemsUp() throws {
    var hotbar = Self.defaultHotbar()
    for uid in ["some-test-id", "some-kind-id", "some-aws-id"] { hotbar.addEntity(Self.entity(uid)) }
    try hotbar.restack(from: 2, to: 4)
    #expect(
      Array(uids(hotbar).prefix(5)) == [
        "welcome-page-entity", "catalog-entity", "some-kind-id", "some-aws-id", "some-test-id",
      ])
    #expect(hotbar.items.count == defaultHotbarCells)
  }

  @Test func movingToTheSameCellDoesNothing() throws {
    var hotbar = Self.defaultHotbar()
    hotbar.addEntity(Self.entity("some-test-id"))
    try hotbar.restack(from: 2, to: 2)
    #expect(hotbar.items[2]?.entity.uid == "some-test-id")
  }

  @Test func aNewItemTakesTheFirstEmptyCell() throws {
    var hotbar = Self.defaultHotbar()
    hotbar.addEntity(Self.entity("some-test-id"))
    hotbar.addEntity(Self.entity("some-aws-id"))
    try hotbar.restack(from: 0, to: 4)
    hotbar.addEntity(Self.entity("some-kind-id"))
    #expect(hotbar.items[0]?.entity.uid == "some-kind-id")
  }

  @Test(arguments: [(-5, 0), (2, -1), (14, 1), (11, 112)])
  func refusesAnIndexOutsideTheHotbar(from: Int, to: Int) {
    var hotbar = Self.defaultHotbar()
    #expect(throws: Hotbar.RestackError.invalidIndex) { try hotbar.restack(from: from, to: to) }
  }

  @Test func removesAnItemAndIgnoresAnUnknownUid() {
    var hotbar = Self.defaultHotbar()
    hotbar.removeEntity("nothing")
    #expect(hotbar.items.compactMap { $0 }.count == 2)
    hotbar.removeEntity("catalog-entity")
    #expect(hotbar.items[1] == nil)
  }

  @Test func addReportsWhatHappened() {
    var hotbar = Self.defaultHotbar()
    #expect(hotbar.addEntity(Self.entity("catalog-entity")) == .alreadyPinned)
    #expect(hotbar.addEntity(Self.entity("x"), at: 12) == .outOfRange)
    #expect(hotbar.addEntity(Self.entity("x"), at: 7) == .added)
    #expect(hotbar.items[7]?.entity.uid == "x")
    for index in 0..<9 { hotbar.addEntity(Self.entity("fill-\(index)")) }
    #expect(hotbar.isFull)
    #expect(hotbar.addEntity(Self.entity("one-too-many")) == .full)
  }

  @Test func togglePinsAndUnpins() {
    var hotbar = Self.defaultHotbar()
    #expect(hotbar.toggleEntity(Self.entity("c")) == .added)
    #expect(hotbar.hasEntity("c"))
    #expect(hotbar.toggleEntity(Self.entity("c")) == nil)
    #expect(!hotbar.hasEntity("c"))
  }

  @Test func switchesAroundTheHotbars() {
    var store = HotbarStoreModel(
      hotbars: [Hotbar(id: "a", name: "A"), Hotbar(id: "b", name: "B"), Hotbar(id: "c", name: "C")],
      activeHotbarId: "a")
    #expect(store.activeDisplayIndex == "1")
    store.switchToPrevious()
    #expect(store.activeHotbarId == "c")
    #expect(store.activeDisplayIndex == "3")
    store.switchToNext()
    #expect(store.activeHotbarId == "a")
    store.switchToNext()
    #expect(store.activeHotbarId == "b")
  }

  @Test func showsQuestionMarksWithoutAnActiveHotbar() {
    #expect(HotbarStoreModel().activeDisplayIndex == "??")
    #expect(HotbarStoreModel(hotbars: [Hotbar(id: "a", name: "A")], activeHotbarId: "gone").activeDisplayIndex == "??")
  }

  @Test func decodesTheStoreOfMain() throws {
    let json = """
      {"hotbars":[{"id":"h1","name":"Default","items":[
        {"entity":{"uid":"welcome-page-entity","name":"Welcome Page","source":"app"}},
        null,
        {"entity":{"uid":"c1","name":"kind"},"params":{"a":"b"}}
      ]}],"activeHotbarId":"h1"}
      """
    let store = try JSONDecoder().decode(HotbarStoreModel.self, from: Data(json.utf8))
    #expect(store.active?.items.count == 3)
    #expect(store.active?.items[1] == nil)
    #expect(store.active?.items[2]?.params == ["a": "b"])

    let encoded = try JSONEncoder().encode(store)
    #expect(try JSONDecoder().decode(HotbarStoreModel.self, from: encoded) == store)
    let text = String(decoding: encoded, as: UTF8.self)
    #expect(text.contains("null"))
  }
}
