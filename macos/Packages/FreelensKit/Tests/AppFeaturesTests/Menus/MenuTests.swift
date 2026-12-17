/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import AppKit
import Observation
import SidecarClient
import Synchronization
import Testing

@testable import AppFeatures

/// A sidecar that records the requests and lets the test push items on a channel.
final class MenuFakeMessaging: ShellMessaging {
  struct State {
    var requests: [(channel: String, payload: JSONValue)] = []
    var streams: [String: AsyncThrowingStream<JSONValue, Error>.Continuation] = [:]
  }

  let state = Mutex(State())

  func push(_ payload: JSONValue, on channel: String) {
    _ = state.withLock { $0.streams[channel] }?.yield(payload)
  }

  func request(_ channel: String, payload: JSONValue) async throws -> JSONValue {
    state.withLock { $0.requests.append((channel, payload)) }
    return .null
  }

  func send(message channel: String, payload: JSONValue) async throws {}

  func messages(on channel: String) async throws -> AsyncThrowingStream<JSONValue, Error> {
    let (stream, continuation) = AsyncThrowingStream<JSONValue, Error>.makeStream()
    state.withLock { $0.streams[channel] = continuation }
    return stream
  }
}

@Suite struct ElectronAcceleratorTests {
  @Test func parsesModifiersAndKey() {
    let accelerator = ElectronAccelerator("Shift+CmdOrCtrl+P")
    #expect(accelerator?.key == "p")
    #expect(accelerator?.modifiers == [.shift, .command])
  }

  @Test func parsesPunctuationAndNamedKeys() {
    #expect(ElectronAccelerator("CmdOrCtrl+[")?.key == "[")
    #expect(ElectronAccelerator("CmdOrCtrl+=")?.key == "=")
    #expect(ElectronAccelerator("CmdOrCtrl++")?.key == "+")
    #expect(ElectronAccelerator("CmdOrCtrl+Plus")?.key == "+")
    #expect(ElectronAccelerator("CmdOrCtrl+numsub")?.key == "-")
    #expect(ElectronAccelerator("Cmd+Q")?.modifiers == [.command])
    #expect(ElectronAccelerator("Alt+F4")?.modifiers == [.option])
  }

  @Test func rejectsWhatItCannotShow() {
    #expect(ElectronAccelerator("Cmd") == nil)
    #expect(ElectronAccelerator("Cmd+Nope") == nil)
    #expect(ElectronAccelerator("") == nil)
  }
}

@Suite struct ApplicationMenuLayoutTests {
  static let payload: JSONValue = [
    [
      "kind": "submenu", "id": "view", "label": "View",
      "children": [
        ["kind": "action", "id": "catalog", "label": "Catalog", "shortcut": "Shift+CmdOrCtrl+C"],
        ["kind": "separator"],
        ["kind": "os-action", "role": "toggleDevTools"],
        ["kind": "separator"],
        ["kind": "action", "id": "zoom-in", "label": "Zoom In", "shortcut": "CmdOrCtrl+Plus"],
        ["kind": "action", "id": "zoom-in-numpad", "label": "Zoom In", "shortcut": "CmdOrCtrl+numadd", "visible": false],
        ["kind": "action", "id": "zoom-in-equals", "label": "Zoom In", "shortcut": "CmdOrCtrl+=", "visible": false],
        ["kind": "separator"],
      ],
    ]
  ]

  @Test func decodesTheMenus() {
    let menus = ApplicationMenuItem.menus(from: Self.payload)
    #expect(menus.count == 1)
    guard case .submenu(_, "View", _, let children) = menus[0] else {
      Issue.record("no submenu")
      return
    }
    #expect(children.count == 8)
  }

  @Test func showsActionsWithoutDuplicateSeparators() {
    let menus = ApplicationMenuItem.menus(from: Self.payload)
    guard case .submenu(_, _, _, let children) = menus[0] else {
      Issue.record("no submenu")
      return
    }
    let shown = ApplicationMenuLayout.shown(children)
    let ids = shown.map { item -> String in
      switch item {
      case .action(let id, _, _, _): id
      case .separator: "-"
      default: "?"
      }
    }
    #expect(ids == ["catalog", "-", "zoom-in"])
  }

  @Test func keepsOnlyHiddenShortcutsThatNoShownItemHas() {
    let hidden = ApplicationMenuLayout.hiddenShortcuts(in: ApplicationMenuItem.menus(from: Self.payload))
    #expect(hidden.map(\.id) == ["zoom-in-equals"])
  }
}

@MainActor
@Suite struct MenuModelTests {
  @Test func appliesTheMenuAndSendsClicks() async {
    let messaging = MenuFakeMessaging()
    let model = ApplicationMenuModel()
    model.connect(to: messaging)
    await waitUntil { messaging.state.withLock { $0.streams["application-menu"] != nil } }
    messaging.push(ApplicationMenuLayoutTests.payload, on: "application-menu")
    await waitUntil { !model.menus.isEmpty }
    #expect(model.items(inMenu: "view").count == 8)
    #expect(model.items(inMenu: "file").isEmpty)

    model.click("catalog")
    await waitUntil { messaging.state.withLock { !$0.requests.isEmpty } }
    let request = messaging.state.withLock { $0.requests }
    #expect(request.first?.channel == "application-menu:click")
    #expect(request.first?.payload == ["id": "catalog"])

    model.disconnect()
    #expect(model.menus.isEmpty)
  }

  @Test func runsALocalActionInsteadOfTheSidecar() async {
    let messaging = MenuFakeMessaging()
    let model = ApplicationMenuModel()
    var ran = false
    model.localActions["go-back"] = { ran = true }
    model.connect(to: messaging)
    model.click("go-back")
    #expect(ran)
    try? await Task.sleep(for: .milliseconds(50))
    #expect(messaging.state.withLock { $0.requests.isEmpty })
  }

  @Test func trayItemsFormATreeAndDisabledItemsDoNotRun() async {
    let messaging = MenuFakeMessaging()
    let model = TrayMenuModel()
    model.connect(to: messaging)
    await waitUntil { messaging.state.withLock { $0.streams["tray-menu"] != nil } }
    messaging.push(
      [
        ["id": "open-app", "parentId": nil, "enabled": true, "label": "Open Freelens"],
        ["id": "sep", "parentId": nil, "enabled": true, "separator": true],
        ["id": "pref", "parentId": nil, "enabled": false, "label": "Preferences", "tooltip": "Open"],
        ["id": "child", "parentId": "pref", "enabled": true, "label": "Child"],
      ], on: "tray-menu")
    await waitUntil { model.items.count == 4 }
    #expect(model.children(of: nil).map(\.id) == ["open-app", "sep", "pref"])
    #expect(model.hasChildren("pref"))
    #expect(model.items[1].isSeparator)
    #expect(model.items[2].isEnabled == false)

    model.click("pref")
    model.click("open-app")
    await waitUntil { messaging.state.withLock { !$0.requests.isEmpty } }
    let requests = messaging.state.withLock { $0.requests }
    #expect(requests.map(\.channel) == ["tray-menu:click"])
    #expect(requests.first?.payload == ["id": "open-app"])
  }
}

@MainActor
@Suite struct SidecarNavigationTests {
  @Test func opensThePageOfANavigationEvent() async {
    let messaging = MenuFakeMessaging()
    let navigator = Navigator()
    let navigation = SidecarNavigation(navigator: navigator)
    navigation.connect(to: messaging)
    await waitUntil { messaging.state.withLock { $0.streams["navigate"] != nil } }

    messaging.push(["url": "/preferences/proxy"], on: "navigate")
    await waitUntil { navigator.current == .preferences(tab: "proxy") }
    #expect(navigator.current == .preferences(tab: "proxy"))

    messaging.push(["noUrl": true], on: "navigate")
    messaging.push(["url": "/catalog"], on: "navigate")
    await waitUntil { navigator.current == .catalog() }
    #expect(navigator.current == .catalog())
    #expect(navigator.canGoBack)

    navigation.disconnect()
  }
}

@MainActor
@Suite struct ReloadTests {
  @Test func reloadAsksTheSidecarForTheDataAgain() async {
    let messaging = MenuFakeMessaging()
    let model = ShellModel()
    await model.connect(to: messaging)
    let before = messaging.state.withLock { $0.requests.count }
    model.reload()
    #expect(model.reloadCount == 1)
    await waitUntil { messaging.state.withLock { $0.requests.count } > before }
    #expect(messaging.state.withLock { $0.requests.count } > before)
    model.disconnect()
  }
}

@MainActor
@Suite struct LocalMenuActionTests {
  @Test func theMenuOpensTheCommandPalette() {
    // The palette opens only while the window has an active entity.
    let shell = CommandPaletteTests.shell()
    let menu = ApplicationMenuModel()
    menu.useLocalActions(of: shell)
    #expect(!shell.commandPalette.isOpen)
    menu.click("open-command-palette")
    #expect(shell.commandPalette.isOpen)
  }

  @Test func backAndForwardFollowTheHistory() {
    let shell = ShellModel()
    let menu = ApplicationMenuModel()
    menu.useLocalActions(of: shell)
    #expect(!menu.isEnabled("go-back"))
    shell.navigator.navigate(to: .catalog())
    #expect(menu.isEnabled("go-back"))
    menu.click("go-back")
    #expect(shell.navigator.current == .welcome)
    #expect(menu.isEnabled("go-forward"))
  }
}

@Suite struct HiddenShortcutMatcherTests {
  let shortcuts: [(id: String, shortcut: ElectronAccelerator)] = [
    ("zoom-in-equals", ElectronAccelerator("CmdOrCtrl+=")!)
  ]

  @Test func matchesTheKeyWithExactlyTheModifiers() {
    #expect(HiddenShortcutMatcher.match(key: "=", flags: [.command], in: shortcuts) == "zoom-in-equals")
    #expect(HiddenShortcutMatcher.match(key: "=", flags: [.command, .shift], in: shortcuts) == nil)
    #expect(HiddenShortcutMatcher.match(key: "=", flags: [], in: shortcuts) == nil)
    #expect(HiddenShortcutMatcher.match(key: "-", flags: [.command], in: shortcuts) == nil)
  }

  @Test func theMenuLayoutHidesTheItemAndKeepsTheShortcut() {
    let payload: JSONValue = [
      ["kind": "submenu", "id": "view", "label": "View", "children": [
        ["kind": "action", "id": "zoom-in-equals", "label": "Zoom In", "shortcut": "CmdOrCtrl+=", "visible": false]
      ]]
    ]
    let menus = ApplicationMenuItem.menus(from: payload)
    #expect(ApplicationMenuLayout.hiddenShortcuts(in: menus).map(\.id) == ["zoom-in-equals"])
  }
}

@Suite struct CloseItemTests {
  @Test func closeWindowKeepsItsElectronShortcut() {
    let items = ApplicationMenuItem.menus(
      from: [["kind": "submenu", "id": "file", "label": "File", "children": [
        ["kind": "os-action", "role": "close", "label": "Close Window", "shortcut": "Shift+Cmd+W"]
      ]]])
    guard case .submenu(_, _, _, let children) = items[0] else { return }
    let close = ApplicationMenuLayout.closeItem(in: children)
    #expect(close?.label == "Close Window")
    #expect(ElectronAccelerator(close?.shortcut ?? "")?.modifiers == [.shift, .command])
  }
}

@MainActor
@Suite struct MenuSlotTests {
  static let payload: JSONValue = [
    ["kind": "submenu", "id": "file", "label": "File", "children": [
      ["kind": "action", "id": "add-cluster", "label": "Add Cluster", "shortcut": "CmdOrCtrl+Shift+A"],
      ["kind": "os-action", "role": "close", "label": "Close Window", "shortcut": "Shift+Cmd+W"],
    ]],
    ["kind": "submenu", "id": "mac", "label": "Freelens", "children": [
      ["kind": "action", "id": "about", "label": "About Freelens"],
      ["kind": "action", "id": "navigate-to-preferences", "label": "Preferences", "shortcut": "CmdOrCtrl+,"],
      ["kind": "action", "id": "navigate-to-extensions", "label": "Extensions"],
      ["kind": "action", "id": "quit", "label": "Quit"],
    ]],
  ]

  /// SwiftUI drops a menu that is empty at launch and never adds it again, so File must have the
  /// items of the Electron File menu before the sidecar sends any, and after it disconnects.
  @Test func theFileMenuHasTheElectronItemsBeforeTheSidecarSendsAny() async {
    let model = ApplicationMenuModel()
    #expect(Self.ids(MenuSlot.file.items(in: model)) == ["add-cluster"])
    let close = ApplicationMenuLayout.closeWindowItem(in: model.items(inMenu: "file"))
    #expect(close.label == "Close Window")
    #expect(close.shortcut == "Shift+Cmd+W")
    guard case .action(_, _, let shortcut?, _) = MenuSlot.file.items(in: model).first else {
      Issue.record("Add Cluster has no shortcut")
      return
    }
    #expect(ElectronAccelerator(shortcut)?.modifiers == [.shift, .command])

    let messaging = MenuFakeMessaging()
    model.connect(to: messaging)
    model.disconnect()
    #expect(Self.ids(MenuSlot.file.items(in: model)) == ["add-cluster"])
    #expect(ApplicationMenuLayout.closeWindowItem(in: model.items(inMenu: "file")).shortcut == "Shift+Cmd+W")
  }

  @Test func theFileMenuTakesTheItemsOfTheSidecar() {
    let model = ApplicationMenuModel()
    model.apply([
      ["kind": "submenu", "id": "file", "label": "File", "children": [
        ["kind": "action", "id": "add-cluster", "label": "Add Cluster", "shortcut": "CmdOrCtrl+Shift+A"],
        ["kind": "action", "id": "extension-item", "label": "From an extension"],
        ["kind": "os-action", "role": "close", "label": "Close", "shortcut": "Shift+Cmd+W"],
      ]]
    ])
    #expect(Self.ids(MenuSlot.file.items(in: model)) == ["add-cluster", "extension-item"])
    #expect(ApplicationMenuLayout.closeWindowItem(in: model.items(inMenu: "file")).label == "Close")
  }

  static func ids(_ items: [ApplicationMenuItem]) -> [String] {
    items.compactMap { item in
      if case .action(let id, _, _, _) = item { id } else { nil }
    }
  }

  @Test func aSlotIsTrackedSoTheMenuShowsTheItemsThatArriveLater() async {
    let model = ApplicationMenuModel()
    let changed = Mutex(false)
    withObservationTracking {
      _ = MenuSlot.file.items(in: model)
    } onChange: {
      changed.withLock { $0 = true }
    }
    model.apply(Self.payload)
    await waitUntil { changed.withLock { $0 } }
    #expect(changed.withLock { $0 })
  }

  @Test func preferencesBelongToTheSettingsWindow() {
    let model = ApplicationMenuModel()
    model.apply(Self.payload)
    let extras = MenuSlot.appExtras.items(in: model).compactMap { item -> String? in
      if case .action(let id, _, _, _) = item { id } else { nil }
    }
    #expect(extras == ["navigate-to-extensions"])
  }
}

@MainActor
@Suite struct WindowOpenerTests {
  @Test func opensTheWindowOnlyWhenNoneIsOpen() {
    var windows = false
    var activated = 0
    var opened = 0
    let opener = WindowOpener(hasWindow: { windows }, activate: { activated += 1 })
    opener.open = { opened += 1 }
    opener.show()
    #expect(opened == 1 && activated == 1)
    windows = true
    opener.show()
    #expect(opened == 1 && activated == 2)
  }

  @Test func aNavigationShowsTheWindowFirst() async {
    let messaging = MenuFakeMessaging()
    let navigator = Navigator()
    var shownAt: ShellRoute?
    let opener = WindowOpener(hasWindow: { true }, activate: { shownAt = navigator.current })
    let navigation = SidecarNavigation(navigator: navigator, windowOpener: opener)
    navigation.connect(to: messaging)
    await waitUntil { messaging.state.withLock { $0.streams["navigate"] != nil } }
    messaging.push(["url": "/catalog"], on: "navigate")
    await waitUntil { navigator.current == .catalog() }
    #expect(shownAt == .welcome)
    #expect(navigator.current == .catalog())
    navigation.disconnect()
  }
}

@MainActor
@Suite struct LastWindowTests {
  /// Closing the only window must not quit the app while the menu bar extra shows: the extra
  /// would go with it. Without the extra, the app quits, as in Electron.
  @Test func theAppQuitsAfterTheLastWindowOnlyWithoutTheMenuBarExtra() {
    let model = ShellModel()
    #expect(!model.quitsWhenLastWindowCloses)
    model.applyUserStore(["preferences": ["showTrayIcon": false]])
    #expect(model.quitsWhenLastWindowCloses)
    model.applyUserStore(["preferences": ["showTrayIcon": true]])
    #expect(!model.quitsWhenLastWindowCloses)
    model.applyUserStore(["preferences": [:]])
    #expect(!model.quitsWhenLastWindowCloses)
  }
}
