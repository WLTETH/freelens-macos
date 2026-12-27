/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import AppKit
import SwiftUI

/// The shortcuts of the dock (`Dock.onKeyDown`). They work while the focus is in the dock.
enum DockShortcut: Equatable {
  case minimise, closeTab, nextTab, previousTab

  /// `keyCode` is the place of the key, as `KeyboardEvent.code`. Cmd+W with Shift or Option is left
  /// to the menu, where it closes the window.
  static func match(keyCode: UInt16, flags: NSEvent.ModifierFlags) -> DockShortcut? {
    switch keyCode {
    case 53 where flags.contains(.shift): .minimise
    case 13 where !flags.isDisjoint(with: [.command, .control]) && flags.isDisjoint(with: [.shift, .option]):
      .closeTab
    case 47 where flags.contains(.control): .nextTab
    case 43 where flags.contains(.control): .previousTab
    default: nil
    }
  }
}

/// A view with the focus that takes some keys of the dock for itself, as xterm stops the keys it
/// handles.
@MainActor
protocol DockKeyClaiming: NSView {
  func claims(keyCode: UInt16, flags: NSEvent.ModifierFlags) -> Bool
}

extension DockStore {
  /// Runs a shortcut, and returns `false` when the dock does not take it.
  @discardableResult
  func perform(_ shortcut: DockShortcut) -> Bool {
    guard isFocused, let selected = selectedTab else { return false }
    switch shortcut {
    case .minimise: close()
    case .closeTab: requestClose(selected.id)
    case .nextTab: selectNeighbour(1)
    case .previousTab: selectNeighbour(-1)
    }
    return true
  }
}

/// Lies behind the dock and follows the events of its window: which side of the edge of the dock was
/// clicked, as the DOM focus of the Electron app does, the shortcuts, and a middle click on a tab.
struct DockEventProbe: NSViewRepresentable {
  let store: DockStore
  let focusRequest: Int

  func makeNSView(context: Context) -> ProbeView {
    let view = ProbeView()
    view.store = store
    view.focusRequest = focusRequest
    return view
  }

  func updateNSView(_ view: ProbeView, context: Context) {
    view.store = store
    guard view.focusRequest != focusRequest else { return }
    view.focusRequest = focusRequest
    Task { @MainActor [weak view] in view?.takeFocus() }
  }

  static func dismantleNSView(_ view: ProbeView, coordinator: ()) {
    view.stop()
  }

  final class ProbeView: NSView {
    var store: DockStore?
    var focusRequest = 0
    private var monitor: Any?

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidMoveToWindow() {
      super.viewDidMoveToWindow()
      guard window != nil else { return stop() }
      guard monitor == nil else { return }
      monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown, .rightMouseDown, .otherMouseUp]) {
        [weak self] event in
        // AppKit calls the handler on the main thread.
        nonisolated(unsafe) let current = event
        let handled = MainActor.assumeIsolated { self?.handle(current) ?? false }
        return handled ? nil : event
      }
    }

    func stop() {
      if let monitor { NSEvent.removeMonitor(monitor) }
      monitor = nil
      store?.isFocused = false
    }

    func takeFocus() {
      resignOutsideResponder()
      store?.isFocused = true
    }

    /// The view with the keyboard focus, when there is one besides the window itself.
    private var responder: NSView? {
      guard let view = window?.firstResponder as? NSView, view !== window?.contentView else { return nil }
      return view
    }

    private func holds(_ view: NSView) -> Bool {
      let frame = view.convert(view.visibleRect, to: self)
      return bounds.contains(CGPoint(x: frame.midX, y: frame.midY))
    }

    private func resignOutsideResponder() {
      if let responder, !holds(responder) { window?.makeFirstResponder(nil) }
    }

    /// Whether the event is used up.
    func handle(_ event: NSEvent) -> Bool {
      guard let store, let window, event.window === window else { return false }
      switch event.type {
      case .keyDown:
        guard window.attachedSheet == nil, let shortcut = DockShortcut.match(keyCode: event.keyCode, flags: event.modifierFlags)
        else { return false }
        if let claiming = window.firstResponder as? any DockKeyClaiming,
          claiming.claims(keyCode: event.keyCode, flags: event.modifierFlags)
        {
          return false
        }
        if let responder { store.isFocused = holds(responder) }
        return store.perform(shortcut)
      case .otherMouseUp:
        guard event.buttonNumber == 2, let id = store.hoveredTabId,
          bounds.contains(convert(event.locationInWindow, from: nil))
        else { return false }
        store.requestClose(id)
        return true
      default:
        let inside = bounds.contains(convert(event.locationInWindow, from: nil))
        if inside { resignOutsideResponder() }
        store.isFocused = inside
        return false
      }
    }
  }
}
