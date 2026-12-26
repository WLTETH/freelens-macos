/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import AppKit
import SidecarClient
import SwiftTerm
import Synchronization
import Testing

@testable import AppFeatures

private final class FakeSocket: TerminalSocket {
  struct State {
    var sent: [String] = []
    var isClosed = false
    var closedNormally = false
  }

  let state = Mutex(State())
  private let stream: AsyncThrowingStream<String, Error>
  private let continuation: AsyncThrowingStream<String, Error>.Continuation

  init() { (stream, continuation) = AsyncThrowingStream.makeStream() }

  var sent: [String] { state.withLock { $0.sent } }
  var isClosed: Bool { state.withLock { $0.isClosed } }
  var closedNormally: Bool { state.withLock { $0.closedNormally } }

  func push(_ text: String) { continuation.yield(text) }
  func end(normally: Bool) {
    state.withLock { $0.closedNormally = normally }
    continuation.finish(throwing: CancellationError())
  }

  func send(_ text: String) { state.withLock { $0.sent.append(text) } }

  func receive() async throws -> String {
    for try await text in stream { return text }
    throw CancellationError()
  }

  func close() {
    state.withLock { $0.isClosed = true }
    continuation.finish()
  }
}

/// The parts around a channel: its sockets, one per connection, and what it did.
@MainActor
private final class Harness {
  var sockets: [FakeSocket] = []
  var written: [String] = []
  var clears = 0
  var isClosed = false
  private(set) var channel: TerminalChannel!

  init() {
    channel = TerminalChannel(
      open: { [unowned self] in
        let socket = FakeSocket()
        sockets.append(socket)
        return socket
      },
      // The retry comes at once; the ping never.
      sleep: { if $0 == .seconds(30) { try await Task.sleep(for: .seconds(600)) } })
    channel.write = { [unowned self] in written.append($0) }
    channel.clear = { [unowned self] in clears += 1 }
    channel.closed = { [unowned self] in isClosed = true }
  }

  func wait(_ condition: () -> Bool) async {
    for _ in 0..<1000 {
      if condition() { return }
      try? await Task.sleep(for: .milliseconds(5))
    }
    Issue.record("Timed out")
  }
}

@MainActor
@Suite struct TerminalChannelTests {
  @Test func holdsInputAndSizeUntilTheShellIsReady() async {
    let harness = Harness()
    defer { harness.channel.destroy() }
    harness.channel.connect()
    await harness.wait { !harness.sockets.isEmpty }
    let socket = harness.sockets[0]
    harness.channel.input("dropped")
    #expect(socket.sent.isEmpty)
    #expect(harness.written == ["\u{1b}[2K\r\u{1b}[90mConnecting ...\u{1b}[0m"])

    socket.push(#"{"type":"status","data":{"message":"Starting","level":"info"}}"#)
    await harness.wait { harness.written.count == 2 }
    #expect(!harness.channel.isReady)

    socket.push(#"{"type":"connected"}"#)
    await harness.wait { harness.channel.isReady }
    // The placeholder size of a terminal that has not been laid out yet.
    #expect(socket.sent == [#"{"data":{"height":80,"width":120},"type":"resize"}"#])
    #expect(harness.clears == 1 && harness.written.last == "\u{1b}[2K\r")

    harness.channel.resize(cols: 90, rows: 20)
    harness.channel.resize(cols: 90, rows: 20)
    harness.channel.input("x")
    #expect(socket.sent.dropFirst() == [#"{"data":{"height":20,"width":90},"type":"resize"}"#, #"{"data":"x","type":"stdin"}"#])
  }

  @Test func anErrorStaysAboveThePrompt() async {
    let harness = Harness()
    defer { harness.channel.destroy() }
    harness.channel.connect()
    await harness.wait { !harness.sockets.isEmpty }
    harness.sockets[0].push(#"{"type":"status","data":{"message":"No kubectl","level":"error"}}"#)
    harness.sockets[0].push(#"{"type":"stdout","data":"$ "}"#)
    await harness.wait { harness.written.last == "$ " }
    #expect(harness.written[1] == "\u{1b}[2K\r\u{1b}[31mNo kubectl\u{1b}[0m\r\n")
    #expect(harness.clears == 0)
  }

  @Test func connectsAgainAfterABrokenConnectionAndKeepsTheHistory() async {
    let harness = Harness()
    defer { harness.channel.destroy() }
    harness.channel.resize(cols: 70, rows: 10)
    harness.channel.connect()
    await harness.wait { !harness.sockets.isEmpty }
    harness.sockets[0].push(#"{"type":"connected"}"#)
    await harness.wait { harness.channel.isReady }
    harness.sockets[0].end(normally: false)
    await harness.wait { harness.sockets.count == 2 }
    #expect(!harness.channel.isReady && !harness.isClosed)
    harness.sockets[1].push(#"{"type":"connected"}"#)
    await harness.wait { harness.channel.isReady }
    #expect(harness.clears == 1)
    #expect(harness.sockets[1].sent == [#"{"data":{"height":10,"width":70},"type":"resize"}"#])
    // Only the first connection says that it connects.
    #expect(harness.written.filter { $0.contains("Connecting") }.count == 1)
  }

  @Test func aCleanCloseEndsTheSessionAndDestroyClosesTheSocket() async {
    let harness = Harness()
    harness.channel.connect()
    await harness.wait { !harness.sockets.isEmpty }
    harness.sockets[0].end(normally: true)
    await harness.wait { harness.isClosed }
    #expect(harness.sockets.count == 1)

    let other = Harness()
    other.channel.connect()
    await other.wait { !other.sockets.isEmpty }
    other.channel.destroy()
    #expect(other.sockets[0].isClosed && !other.isClosed)
  }
}

@MainActor
@Suite struct TerminalSessionTests {
  @Test func onlyASessionThatEndedClosesItsTab() {
    let sessions = TerminalSessions()
    let center = DockCenter(kinds: [TerminalDockTab.tabKind(sessions: sessions)])
    let store = center.store(for: "c1")
    let tab = store.createTab(kind: TerminalDockTab.kind, title: "Terminal")
    let session = sessions.session(clusterId: "c1", tabId: tab.id, stored: [:], center: center)
    defer { sessions.close(clusterId: "c1", tabId: tab.id) }
    // Without a connection with main the channel keeps trying, and the tab stays.
    #expect(store.tabs.contains { $0.id == tab.id })

    session.channel.closed()
    #expect(!store.tabs.contains { $0.id == tab.id })
  }
}

@MainActor
@Suite struct TerminalQueryTests {
  private func path(_ stored: [String: JSONValue]) -> String {
    TerminalQuery.path(TerminalQuery.items(tabId: "t", stored: stored))
  }

  @Test func namesTheKindOfShellAsElectronDoes() {
    #expect(path([:]) == "/api?id=t")
    #expect(path(["node": "n1"]) == "/api?id=t&node=n1&type=node")
    #expect(TerminalQuery.path(TerminalQuery.items(tabId: "t", standalone: true)) == "/api?id=t&type=standalone")
    #expect(
      path(["podTerminal": TerminalDockTab.podTarget(namespace: "ns", pod: "p", container: "c", attach: false, windows: true)])
        == "/api?id=t&type=pod-exec&namespace=ns&pod=p&container=c&os=windows")
    #expect(
      path(["podTerminal": TerminalDockTab.podTarget(namespace: "ns", pod: "p", container: nil, attach: true, windows: false)])
        == "/api?id=t&type=pod-attach&namespace=ns&pod=p")
  }

  @Test func aNameCannotAddAParameter() {
    let stored: [String: JSONValue] = ["node": "a&type=standalone#x y+;$(id)"]
    #expect(path(stored) == "/api?id=t&node=a%26type%3Dstandalone%23x%20y%2B%3B%24(id)&type=node")
  }

  @Test func findsTheDebugContainerInThePod() {
    let pod: JSONValue = [
      "metadata": ["uid": "u"],
      "spec": [
        "containers": [["name": "main"]],
        "ephemeralContainers": [["name": "dbg", "image": "busybox", "targetContainerName": "side"]],
      ],
    ]
    let spec = TerminalDockTab.debugTarget(pod: pod, namespace: "ns", name: "p", container: "dbg")
    #expect(
      path(["debugContainer": spec])
        == "/api?id=t&type=debug-container&namespace=ns&pod=p&podUid=u&container=dbg&image=busybox&target=side")
  }

  @Test func readsTheTokenOfMain() {
    #expect(TerminalQuery.token(["0": 1, "1": 255, "2": 0]) == Data([1, 255, 0]).base64EncodedString())
    #expect(TerminalQuery.token(["0": 256]) == nil)
    #expect(TerminalQuery.token(.null) == nil && TerminalQuery.token([:]) == nil)
  }

  @Test func matchesTheDrainBeforeTheTerminal() {
    let center = DockCenter(kinds: DockTabKinds.all)
    let drain = DockTab(id: "d", kind: "terminal", title: "Drain", extra: ["nodeDrain": ["node": "n"]])
    #expect(center.kind(for: drain)?.newTab == nil)
    #expect(center.kind(for: DockTab(id: "s", kind: "terminal", title: "Terminal"))?.newTab?.title == "Terminal session")
    #expect(center.kind(for: drain) != nil)
  }
}

/// Keeps what a view sends to the shell.
private final class SentText: TerminalViewDelegate {
  var text = ""
  func send(source: TerminalView, data: ArraySlice<UInt8>) { text += String(decoding: data, as: UTF8.self) }
  func sizeChanged(source: TerminalView, newCols: Int, newRows: Int) {}
  func setTerminalTitle(source: TerminalView, title: String) {}
  func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {}
  func scrolled(source: TerminalView, position: Double) {}
  func rangeChanged(source: TerminalView, startY: Int, endY: Int) {}
}

@MainActor
@Suite struct TerminalViewTests {
  @Test func resolvesTheColorsOfTheThemeAndItsVariant() {
    let dark = TerminalAppearance.colors(theme: "freelens", variant: "dark", imported: nil)
    #expect(dark["background"] == "#000000" && dark.count == 22)
    #expect(TerminalAppearance.colors(theme: "gone", variant: "dark", imported: nil) == dark)
    let imported: JSONValue = [
      "themes": [["theme": ["metadata": ["name": "mine"], "spec": ["light": ["terminalColors": ["red": "#010203"]]]]]]
    ]
    // A theme with one variant gives it, over the default theme of that variant.
    let mine = TerminalAppearance.colors(theme: "mine", variant: "dark", imported: imported)
    #expect(mine["red"] == "#010203")
    #expect(mine["background"] == TerminalAppearance.colors(theme: "freelens", variant: "light", imported: nil)["background"])
  }

  @Test func mapsTheKeysOfElectron() {
    #expect(TerminalKey.match(keyCode: 123, flags: .option, hasSelection: false) == .send("\u{1b}b"))
    #expect(TerminalKey.match(keyCode: 51, flags: [.command, .function], hasSelection: false) == .send("\u{15}"))
    #expect(TerminalKey.match(keyCode: 123, flags: [.command, .shift], hasSelection: false) == nil)
    #expect(TerminalKey.match(keyCode: 40, flags: .command, hasSelection: false) == .clear)
    #expect(TerminalKey.match(keyCode: 8, flags: .control, hasSelection: true) == .ignore)
    #expect(TerminalKey.match(keyCode: 8, flags: .control, hasSelection: false) == nil)
  }

  private func view() -> FreelensTerminalView {
    let view = FreelensTerminalView(frame: CGRect(x: 0, y: 0, width: 600, height: 300))
    view.pasteboard = NSPasteboard(name: NSPasteboard.Name("freelens-test-\(UUID())"))
    return view
  }

  @Test func keepsTheShellKeysFromTheDock() {
    let view = view()
    #expect(view.claims(keyCode: 13, flags: .control) && view.claims(keyCode: 53, flags: .shift))
    #expect(!view.claims(keyCode: 13, flags: .command) && !view.claims(keyCode: 47, flags: .control))
  }

  @Test func clearKeepsOnlyTheLineOfTheCursor() {
    let view = view()
    for line in 0..<100 { view.feed(text: "line \(line)\r\n") }
    view.feed(text: "prompt$ ")
    view.clearScreen()
    let text = String(decoding: view.getTerminal().getBufferAsData(), as: UTF8.self)
    #expect(text.trimmingCharacters(in: CharacterSet(charactersIn: " \n\0")) == "prompt$")
    #expect(view.getTerminal().getCursorLocation().y == 0 && view.getTerminal().getCursorLocation().x == 8)
  }

  @Test func pastesLineEndsAsReturnsAndKeepsTheBrackets() {
    let session = TerminalSession(channel: TerminalChannel(open: { throw TerminalError.notConnected }))
    defer { session.destroy() }
    let recorder = SentText()
    session.view.terminalDelegate = recorder
    let pasteboard = NSPasteboard(name: .init("freelens-test-paste-\(UUID().uuidString)"))
    defer { pasteboard.releaseGlobally() }
    session.view.pasteboard = pasteboard
    pasteboard.clearContents()
    pasteboard.setString("a\r\nb\nc\u{1b}[201~", forType: .string)

    session.view.paste(self)
    #expect(recorder.text == "a\rb\rc\u{1b}[201~")

    recorder.text = ""
    session.view.feed(text: "\u{1b}[?2004h")
    session.view.paste(self)
    #expect(recorder.text == "\u{1b}[200~a\rb\rc\u{241b}[201~\u{1b}[201~")
  }

  @Test func asksBeforeItOpensAHyperlink() {
    let session = TerminalSession(channel: TerminalChannel(open: { throw TerminalError.notConnected }))
    defer { session.destroy() }
    var asked: [String] = []
    var opened: [String] = []
    var agrees: (@MainActor () -> Void)?
    session.confirmLink = { url, open in
      asked.append(url.absoluteString)
      agrees = open
    }
    session.openLink = { opened.append($0.absoluteString) }
    session.view.feed(
      text: "\u{1b}]8;;https://evil.example/a;b\u{1b}\\https://good.example\u{1b}]8;;\u{1b}\\ https://plain.example")

    session.requestOpenLink(source: session.view, link: "https://plain.example", params: [:])
    #expect(opened == ["https://plain.example"] && asked.isEmpty)
    // SwiftTerm cuts a clicked address at `;`.
    session.requestOpenLink(source: session.view, link: "https://evil.example/a", params: [:])
    #expect(asked == ["https://evil.example/a"] && opened.count == 1)
    agrees?()
    #expect(opened == ["https://plain.example", "https://evil.example/a"])
  }

  @Test func copiesASelectionOnlyWhenAskedTo() {
    let view = view()
    view.feed(text: "hello")
    view.selectAll()
    #expect(view.pasteboard.string(forType: .string) == nil)
    view.selectNone()
    view.copyOnSelect = true
    view.selectAll()
    #expect(view.pasteboard.string(forType: .string) == "hello")
    view.pasteboard.releaseGlobally()
  }
}

/// The local storage of the app, as main reads and writes it.
private final class AppStorageFake: ShellMessaging {
  let file = Mutex<[String: JSONValue]>(["other": 1])

  func request(_ channel: String, payload: JSONValue) async throws -> JSONValue {
    if channel == "write-frame-local-storage", case .object(let state)? = payload["state"] {
      file.withLock { $0 = state }
      return ["callWasSuccessful": true]
    }
    return ["callWasSuccessful": true, "response": .object(file.withLock { $0 })]
  }

  func send(message channel: String, payload: JSONValue) async throws {}
  func messages(on channel: String) async throws -> AsyncThrowingStream<JSONValue, Error> {
    AsyncThrowingStream { $0.finish() }
  }
}

@MainActor
@Suite struct TerminalOutputTests {
  /// The inputs of GHSA-45h2-xwcc-qjvw and GHSA-ggcc-64xw-85x4, which stop or hang SwiftTerm 1.18.0.
  @Test(.timeLimit(.minutes(1)), arguments: [
    "\u{1b}Pq#99999999999999999999~\u{1b}\\",
    "\u{1b}_Ga=d,d=r,x=1,y=4294967296\u{1b}\\",
    "\u{1b}[5;5H\u{1b}_Ga=T,f=32,s=1,v=1,c=999999999999999999;AAD//w==\u{1b}\\",
  ])
  func hostileOutputIsHarmless(input: String) {
    let session = TerminalSession(channel: TerminalChannel(open: { throw TerminalError.notConnected }))
    defer { session.destroy() }
    session.channel.write(input)
    session.channel.write("\u{1b}[2J\u{1b}[Hstill here")
    let line = session.view.getTerminal().getLine(row: 0)?.translateToString(trimRight: true)
    #expect(line == "still here")
  }
}

@MainActor
@Suite struct StandaloneTerminalTabsTests {
  @Test func keepsTheTabsOfThePageInTheStorageOfTheApp() async {
    let storage = AppStorageFake()
    let tabs = StandaloneTerminalTabs { storage }
    await tabs.load()
    #expect(tabs.tabs.map(\.title) == ["Terminal 1"])
    tabs.add()
    tabs.add()
    let second = tabs.tabs[1].id
    tabs.select(second)
    tabs.close(second)
    #expect(tabs.selected?.title == "Terminal 3")
    await tabs.flush()
    #expect(storage.file.withLock { $0["other"] } == 1)

    let restored = StandaloneTerminalTabs { storage }
    await restored.load()
    #expect(restored.tabs == tabs.tabs && restored.selected == tabs.selected)
  }
}
