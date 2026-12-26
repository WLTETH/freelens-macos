/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import AppKit
import SwiftTerm
import SwiftUI

/// One shell with its view. It lives outside of the SwiftUI views, from the first show of its tab
/// until the tab closes or the cluster disconnects.
@MainActor
final class TerminalSession {
  let view: FreelensTerminalView
  let channel: TerminalChannel
  private var appearance: TerminalAppearance?
  /// Opens an address in the browser.
  var openLink: (URL) -> Void = { _ in }
  /// Asks before the address of a hyperlink opens, and calls back when the user agrees.
  lazy var confirmLink: (URL, @escaping @MainActor () -> Void) -> Void = { [weak view] url, open in
    guard let window = view?.window else { return }
    let alert = NSAlert()
    alert.messageText = "Do you want to navigate to \(url.absoluteString)?"
    alert.informativeText = "WARNING: This link could potentially be dangerous"
    alert.addButton(withTitle: "Open")
    alert.addButton(withTitle: "Cancel")
    alert.beginSheetModal(for: window) { if $0 == .alertFirstButtonReturn { open() } }
  }
  private(set) var background = NSColor.textBackgroundColor

  init(channel: TerminalChannel) {
    self.channel = channel
    view = FreelensTerminalView(
      frame: CGRect(x: 0, y: 0, width: 800, height: 240), font: nil,
      options: TerminalOptions(cursorStyle: .blinkBar, scrollback: 1000))
    // Option types characters, as in xterm; the words move with Option and the arrows.
    view.optionAsMetaKey = false
    view.linkHighlightMode = .hover
    view.terminalDelegate = self
    channel.write = { [weak view] in view?.feed(text: $0) }
    channel.clear = { [weak view] in view?.clearScreen() }
    let terminal = view.getTerminal()
    channel.resize(cols: terminal.cols, rows: terminal.rows)
  }

  func apply(_ next: TerminalAppearance) {
    view.copyOnSelect = next.copyOnSelect
    guard next != appearance else { return }
    let previous = appearance
    appearance = next
    if previous?.fontFamily != next.fontFamily || previous?.fontSize != next.fontSize {
      view.font = TerminalFontLoader.font(family: next.fontFamily, size: next.fontSize)
    }
    view.installColors(next.ansiColors)
    background = next.color("background") ?? .textBackgroundColor
    view.nativeBackgroundColor = background
    view.nativeForegroundColor = next.color("foreground") ?? .textColor
    if let cursor = next.color("cursor") { view.caretColor = cursor }
    view.caretTextColor = next.color("cursorAccent")
    if let selection = next.color("selectionBackground") { view.selectedTextBackgroundColor = selection }
  }

  /// Runs a key of `TerminalKey`; `false` for a key the view handles itself.
  func perform(_ event: NSEvent) -> Bool {
    let hasSelection = view.getSelection()?.isEmpty == false
    guard let key = TerminalKey.match(keyCode: event.keyCode, flags: event.modifierFlags, hasSelection: hasSelection)
    else { return false }
    switch key {
    case .send(let data): channel.input(data)
    case .clear: view.clearScreen()
    case .ignore: break
    }
    return true
  }

  func destroy() {
    channel.destroy()
    view.removeFromSuperview()
  }
}

extension TerminalSession: @preconcurrency TerminalViewDelegate {
  func send(source: TerminalView, data: ArraySlice<UInt8>) { channel.input(String(decoding: data, as: UTF8.self)) }

  func sizeChanged(source: TerminalView, newCols: Int, newRows: Int) { channel.resize(cols: newCols, rows: newRows) }

  func requestOpenLink(source: TerminalView, link: String, params: [String: String]) {
    // Only web addresses, as the web links addon: the text of a shell must not open files or apps.
    // A drag that ends over a link selects it, and does not open it.
    guard view.getSelection()?.isEmpty != false, let url = URL(string: link),
      ["http", "https"].contains(url.scheme?.lowercased())
    else { return }
    // As xterm: the text of an OSC 8 hyperlink can hide its address, so ask. An address that shows
    // as text opens at once.
    if isHyperlink(link) {
      confirmLink(url) { [weak self] in self?.openLink(url) }
    } else {
      openLink(url)
    }
  }

  /// Whether a cell on the screen is an OSC 8 hyperlink to the address.
  private func isHyperlink(_ link: String) -> Bool {
    let terminal = view.getTerminal()
    return (0..<terminal.rows).contains { row in
      (0..<terminal.cols).contains { col in
        guard
          let address = terminal.link(at: .screen(Position(col: col, row: row)), mode: .explicitOnly)
        else { return false }
        // SwiftTerm reports the address of a clicked hyperlink only up to its first `;`.
        return address == link || address.hasPrefix(link + ";")
      }
    }
  }

  func bell(source: TerminalView) {}
  func setTerminalTitle(source: TerminalView, title: String) {}
  func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {}
  func scrolled(source: TerminalView, position: Double) {}
  func rangeChanged(source: TerminalView, startY: Int, endY: Int) {}
}

/// Shows the view of a session, with the padding and the background of the Electron terminal.
struct TerminalHost: NSViewRepresentable {
  let session: TerminalSession
  let appearance: TerminalAppearance

  func makeNSView(context: Context) -> HostView { HostView() }

  func updateNSView(_ host: HostView, context: Context) {
    session.apply(appearance)
    host.show(session)
  }

  static func dismantleNSView(_ host: HostView, coordinator: ()) { host.stop() }

  final class HostView: NSView {
    private static let padding: CGFloat = 16
    private var session: TerminalSession?
    private var monitor: Any?

    func show(_ next: TerminalSession) {
      wantsLayer = true
      layer?.backgroundColor = next.background.cgColor
      guard session !== next || next.view.superview !== self else { return }
      session?.view.removeFromSuperview()
      session = next
      addSubview(next.view)
      needsLayout = true
      takeFocusSoon()
    }

    override func layout() {
      super.layout()
      let frame = bounds.insetBy(dx: Self.padding, dy: Self.padding)
      if frame.width > 0, frame.height > 0 { session?.view.frame = frame }
    }

    private func takeFocusSoon() {
      Task { @MainActor [weak self] in
        // As `onActivate`, which waits so that the tab does not take the focus back.
        try? await Task.sleep(for: .milliseconds(250))
        guard let self, let view = session?.view, view.superview === self else { return }
        window?.makeFirstResponder(view)
      }
    }

    override func viewDidMoveToWindow() {
      super.viewDidMoveToWindow()
      guard window != nil else { return stop() }
      takeFocusSoon()
      guard monitor == nil else { return }
      monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
        // AppKit calls the handler on the main thread.
        nonisolated(unsafe) let current = event
        let handled = MainActor.assumeIsolated { self?.handle(current) ?? false }
        return handled ? nil : event
      }
    }

    private func handle(_ event: NSEvent) -> Bool {
      guard let window, event.window === window, let session, window.firstResponder === session.view else {
        return false
      }
      return session.perform(event)
    }

    func stop() {
      if let monitor { NSEvent.removeMonitor(monitor) }
      monitor = nil
    }
  }
}
