/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import AppKit
import SidecarClient
import SwiftUI
import Synchronization
import Testing

@testable import AppFeatures

/// The local storage file of one cluster, as main reads and writes it.
private final class FrameStorageFake: ShellMessaging {
  private let file = Mutex<[String: JSONValue]>([:])

  init(_ state: [String: JSONValue] = [:]) { file.withLock { $0 = state } }

  var state: [String: JSONValue] { file.withLock { $0 } }

  func request(_ channel: String, payload: JSONValue) async throws -> JSONValue {
    if channel == "write-frame-local-storage", case .object(let state)? = payload["state"] {
      file.withLock { $0 = state }
      return ["callWasSuccessful": true]
    }
    return ["callWasSuccessful": true, "response": .object(state)]
  }

  func send(message channel: String, payload: JSONValue) async throws {}

  func messages(on channel: String) async throws -> AsyncThrowingStream<JSONValue, Error> {
    AsyncThrowingStream { $0.finish() }
  }
}

@MainActor
private final class Closed {
  var ids: [String] = []
}

@MainActor
private func center(
  storage: FrameStorageFake = FrameStorageFake(), closed: Closed = Closed(),
  confirmation: DockCloseConfirmation? = nil, isValid: Bool = true
) -> DockCenter {
  let kind = DockTabKind(
    kind: "terminal", systemImage: "terminal", content: { _, _ in EmptyView() },
    confirmClose: { _, _ in confirmation }, onClose: { tab, _ in closed.ids.append(tab.id) },
    isValid: { _, context in
      // As a kind that reads the data of its tabs.
      _ = await context.storage.read("tab-data")
      return isValid
    })
  return DockCenter(
    kinds: [kind],
    persistence: { id in DockStoragePersistence(storage: FrameStorage(clusterId: id) { storage }) })
}

@MainActor
private func loadedStore(_ docks: DockCenter) async -> DockStore {
  let store = docks.store(for: "c1")
  await store.load()
  return store
}

@MainActor
@Suite struct DockStoreTests {
  @Test func startsWithTheClosedTerminalTabOfTheElectronApp() async {
    let docks = center()
    defer { withExtendedLifetime(docks) {} }
    let store = await loadedStore(docks)
    #expect(store.tabs.map(\.title) == ["Terminal"])
    #expect(store.selectedTabId == "terminal")
    #expect(!store.isOpen && store.height == 300)
  }

  @Test func numbersTheTitlesOfAKindAsElectronDoes() async {
    let docks = center()
    defer { withExtendedLifetime(docks) {} }
    let store = await loadedStore(docks)
    #expect(store.createTab(kind: "terminal", title: "Terminal").title == "Terminal (2)")
    #expect(store.createTab(kind: "terminal", title: "Terminal").title == "Terminal (3)")
    #expect(store.createTab(kind: "edit-resource", title: "Pod: a").title == "Pod: a")
    store.closeTab(store.tabs[1].id)
    #expect(store.createTab(kind: "terminal", title: "Terminal").title == "Terminal (2)")
  }

  @Test func selectsTheNextTabOrThePreviousWhenTheSelectedOneCloses() async {
    let closed = Closed()
    let docks = center(closed: closed)
    defer { withExtendedLifetime(docks) {} }
    let store = await loadedStore(docks)
    let second = store.createTab(kind: "terminal", id: "b")
    store.createTab(kind: "terminal", id: "c")
    store.selectTab(second.id)
    store.closeTab("b")
    #expect(store.selectedTabId == "c")
    store.closeTab("c")
    #expect(store.selectedTabId == "terminal")
    store.closeTab("terminal")
    #expect(store.tabs.isEmpty && !store.isOpen && store.selectedTabId == nil)
    #expect(closed.ids == ["b", "c", "terminal"])
  }

  @Test func closesOthersAndSidesAndKeepsPinnedTabs() async {
    let docks = center()
    defer { withExtendedLifetime(docks) {} }
    let store = await loadedStore(docks)
    store.createTab(kind: "terminal", id: "pinned", pinned: true)
    for id in ["a", "b", "c"] { store.createTab(kind: "terminal", id: id) }
    store.closeTabsToTheRight("a")
    #expect(store.tabs.map(\.id) == ["terminal", "pinned", "a"])
    store.closeTabsToTheLeft("a")
    #expect(store.tabs.map(\.id) == ["pinned", "a"])
    store.createTab(kind: "terminal", id: "d")
    store.closeOtherTabs("a")
    #expect(store.tabs.map(\.id) == ["pinned", "a"])
    store.closeAllTabs()
    #expect(store.tabs.map(\.id) == ["pinned"])
  }

  @Test func asksBeforeItClosesATabOfAKindThatConfirms() async {
    let docks = center(confirmation: DockCloseConfirmation(message: "Close?", labelOk: "Close"))
    let store = await loadedStore(docks)
    store.requestClose("terminal")
    await waitUntilLoaded { docks.confirm.request != nil }
    #expect(store.tabs.count == 1)
    await docks.confirm.confirmRequest()
    await waitUntilLoaded { store.tabs.isEmpty }
  }

  @Test func keepsTheStateOfElectronAndTheOtherEntriesOfTheFile() async {
    let drain: JSONValue = [
      "id": "d", "kind": "terminal", "title": "Drain: n1", "pinned": false,
      "nodeDrain": ["node": "n1", "requestedAt": 1],
    ]
    let saved: JSONValue = ["height": 420, "tabs": [drain], "selectedTabId": "d", "isOpen": true]
    let storage = FrameStorageFake(["dock": saved, "port_forwards": []])
    let docks = center(storage: storage)
    defer { withExtendedLifetime(docks) {} }
    let store = await loadedStore(docks)
    #expect(store.height == 420 && store.isOpen && store.selectedTab?.extra["nodeDrain"] != nil)
    store.renameTab("d", title: "Renamed")
    await store.flush()
    #expect(storage.state["port_forwards"] == [])
    #expect(storage.state["dock"]?["tabs"] == .array([DockTab(stored: drain).map {
      var tab = $0
      tab.title = "Renamed"
      return tab.stored
    }!]))
  }

  @Test func removesTheEntryWhenTheStateIsTheDefault() async {
    let storage = FrameStorageFake(["other": 1])
    let docks = center(storage: storage)
    defer { withExtendedLifetime(docks) {} }
    let store = await loadedStore(docks)
    store.open()
    await store.flush()
    #expect(storage.state["dock"]?["isOpen"] == true)
    store.close()
    await store.flush()
    #expect(storage.state == ["other": 1])
  }

  @Test func keepsATabThatWasCreatedBeforeTheStateArrived() async {
    let storage = FrameStorageFake(["dock": ["height": 200, "tabs": [], "isOpen": false]])
    let docks = center(storage: storage)
    defer { withExtendedLifetime(docks) {} }
    let store = docks.store(for: "c1")
    store.createTab(kind: "terminal", id: "early")
    await store.load()
    await store.flush()
    #expect(store.tabs.map(\.id) == ["early"] && store.isOpen && store.height == 200)
    #expect(storage.state["dock"]?["selectedTabId"] == "early")
  }

  @Test func closesASavedTabThatIsNotValidAnyMore() async {
    let docks = center(isValid: false)
    defer { withExtendedLifetime(docks) {} }
    let store = await loadedStore(docks)
    #expect(store.tabs.isEmpty)
  }

  @Test func keepsTheHeightWithinTheLimitsOfElectron() async {
    let docks = center()
    defer { withExtendedLifetime(docks) {} }
    let store = await loadedStore(docks)
    store.setMaxHeight(500)
    store.setHeight(1000)
    #expect(store.height == 500)
    store.setHeight(20)
    #expect(store.height == 100)
    store.open()
    store.resize(to: 50)
    #expect(!store.isOpen)
    store.resize(to: 250)
    #expect(store.isOpen && store.height == 250)
    store.setMaxHeight(150)
    #expect(store.height == 150)
  }

  @Test func opensWhenItFillsTheFrame() async {
    let docks = center()
    defer { withExtendedLifetime(docks) {} }
    let store = await loadedStore(docks)
    store.toggleFillSize()
    #expect(store.isOpen && store.fullSize)
    store.toggle()
    #expect(!store.isOpen)
    store.toggle()
    #expect(store.fullSize)
  }
}

/// A file whose reads are slow, so that writes that did not wait for each other would overlap.
private final class SlowStorage: ShellMessaging {
  let file = FrameStorageFake()

  func request(_ channel: String, payload: JSONValue) async throws -> JSONValue {
    let answer = try await file.request(channel, payload: payload)
    if channel == "read-frame-local-storage" { try await Task.sleep(for: .milliseconds(20)) }
    return answer
  }

  func send(message channel: String, payload: JSONValue) async throws {}

  func messages(on channel: String) async throws -> AsyncThrowingStream<JSONValue, Error> {
    AsyncThrowingStream { $0.finish() }
  }
}

@MainActor
@Suite struct FrameStorageTests {
  @Test func keepsTheEntriesOfSavesThatRunAtTheSameTime() async {
    let storage = SlowStorage()
    let dock = DockStoragePersistence(storage: FrameStorage(clusterId: "c2") { storage })
    let forwards = FrameStoragePersistence(clusterId: "c2", messaging: storage)
    async let first: Void = dock.save(["isOpen": true])
    async let second: Void = forwards.save([PortForwardFixtures.forward("web")])
    _ = await (first, second)
    #expect(storage.file.state["dock"] == ["isOpen": true])
    #expect(storage.file.state["port_forwards"] != nil)
  }
}

@MainActor
@Suite struct DockTabRowTests {
  @Test func shrinksTheTabsToTheirShareAndNotBelowTheMinimum() {
    #expect(DockTabRow.widths(ideal: [80, 200], available: 500) == [120, 200])
    #expect(DockTabRow.widths(ideal: [130, 300, 300], available: 530) == [130, 200, 200])
    #expect(DockTabRow.widths(ideal: [300, 300, 300], available: 200) == [120, 120, 120])
    #expect(DockWheelProbe.delta(x: 0, y: -1, precise: false) == 40)
    #expect(DockWheelProbe.delta(x: 5, y: 1, precise: true) == nil)
  }
}

@MainActor
@Suite struct DockFrameTests {
  @Test func limitsTheHeightOfAStoreThatArrivesAtTheSameSize() async {
    let storage = FrameStorageFake(["dock": ["height": 2000, "tabs": [], "isOpen": true]])
    let docks = center(storage: storage)
    defer { withExtendedLifetime(docks) {} }
    let first = docks.store(for: "frame-a")
    let second = docks.store(for: "frame-b")
    await second.load()
    func frame(_ store: DockStore?) -> DockFrame {
      DockFrame(content: AnyView(Color.clear), store: store, confirm: docks.confirm)
    }
    let view = NSHostingView(rootView: frame(nil))
    view.sizingOptions = []
    let window = NSWindow(
      contentRect: CGRect(x: 0, y: 0, width: 800, height: 600), styleMask: [.borderless], backing: .buffered,
      defer: false)
    window.isReleasedWhenClosed = false
    window.contentView = view
    window.orderFrontRegardless()
    defer { window.close() }

    view.rootView = frame(first)
    await waitUntilLoaded { first.shownHeight <= 518 && first.maxHeight == 518 }
    view.rootView = frame(second)
    await waitUntilLoaded { second.maxHeight == 518 }
    #expect(second.maxHeight == 518)
    #expect(second.shownHeight == 518)
    #expect(second.height == 2000)
  }
}

@MainActor
@Suite struct DockShortcutTests {
  @Test func matchesTheKeysOfTheElectronDock() {
    #expect(DockShortcut.match(keyCode: 53, flags: .shift) == .minimise)
    #expect(DockShortcut.match(keyCode: 53, flags: []) == nil)
    #expect(DockShortcut.match(keyCode: 13, flags: .command) == .closeTab)
    #expect(DockShortcut.match(keyCode: 13, flags: .control) == .closeTab)
    #expect(DockShortcut.match(keyCode: 13, flags: [.command, .shift]) == nil)
    #expect(DockShortcut.match(keyCode: 47, flags: .control) == .nextTab)
    #expect(DockShortcut.match(keyCode: 43, flags: .control) == .previousTab)
    #expect(DockShortcut.match(keyCode: 43, flags: .command) == nil)
  }

  @Test func worksOnlyWhileTheDockHasTheFocus() async {
    let docks = center()
    defer { withExtendedLifetime(docks) {} }
    let store = await loadedStore(docks)
    store.createTab(kind: "terminal", id: "b")
    #expect(!store.perform(.closeTab))
    store.isFocused = true
    #expect(store.perform(.previousTab) && store.selectedTabId == "terminal")
    #expect(store.perform(.previousTab) && store.selectedTabId == "terminal")
    #expect(store.perform(.nextTab) && store.selectedTabId == "b")
    #expect(store.perform(.minimise) && !store.isOpen)
    #expect(store.perform(.closeTab) && store.tabs.map(\.id) == ["terminal"])
  }
}

@MainActor
@Suite struct DockEventProbeTests {
  private func commandW(_ window: NSWindow) throws -> NSEvent {
    try #require(
      NSEvent.keyEvent(
        with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0, windowNumber: window.windowNumber,
        context: nil, characters: "w", charactersIgnoringModifiers: "w", isARepeat: false, keyCode: 13))
  }

  private func click(_ window: NSWindow, y: Double) throws -> NSEvent {
    try #require(
      NSEvent.mouseEvent(
        with: .leftMouseDown, location: CGPoint(x: 10, y: y), modifierFlags: [], timestamp: 0,
        windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
  }

  /// Cmd+W closes a tab only after a click in the dock; after a click elsewhere it stays with the window.
  @Test func takesCommandWOnlyWhileTheDockHasTheFocus() async throws {
    let docks = center()
    defer { withExtendedLifetime(docks) {} }
    let store = await loadedStore(docks)
    let window = NSWindow(
      contentRect: CGRect(x: 0, y: 0, width: 400, height: 400), styleMask: [.titled], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    let probe = DockEventProbe.ProbeView(frame: CGRect(x: 0, y: 0, width: 400, height: 100))
    probe.store = store
    window.contentView?.addSubview(probe)
    defer { probe.stop() }

    #expect(!probe.handle(try commandW(window)))
    #expect(!probe.handle(try click(window, y: 50)))
    #expect(store.isFocused)
    #expect(!probe.handle(try click(window, y: 300)))
    #expect(!probe.handle(try commandW(window)))
    #expect(store.tabs.count == 1)

    _ = probe.handle(try click(window, y: 50))
    #expect(probe.handle(try commandW(window)))
    #expect(store.tabs.isEmpty)
  }
}
