/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import AppKit
import SwiftUI

/// The tabs in a row, as the flex rules of `dock-tab.module.scss` size them: each takes an equal
/// share of the width, no more than its content needs and no less than 120 points.
struct DockTabRow: Layout {
  static let minimum: Double = 120

  let available: Double

  /// The widths of tabs whose contents need `ideal`, in `available` points.
  static func widths(ideal: [Double], available: Double) -> [Double] {
    let wanted = ideal.map { max($0, minimum) }
    guard wanted.reduce(0, +) > available else { return wanted }
    // The share is what the tabs that need more than it have left, evenly divided.
    var rest = available
    var count = wanted.count
    var share = minimum
    for width in wanted.sorted() {
      share = max(minimum, rest / Double(count))
      if width > share { break }
      rest -= width
      count -= 1
    }
    return wanted.map { min($0, share) }
  }

  private func widths(_ subviews: Subviews) -> [Double] {
    Self.widths(ideal: subviews.map { Double($0.sizeThatFits(.unspecified).width) }, available: available)
  }

  func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
    let height = subviews.map { $0.sizeThatFits(.unspecified).height }.max() ?? 0
    return CGSize(width: widths(subviews).reduce(0, +), height: height)
  }

  func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
    var x = bounds.minX
    for (subview, width) in zip(subviews, widths(subviews)) {
      subview.place(
        at: CGPoint(x: x, y: bounds.minY), proposal: ProposedViewSize(width: width, height: bounds.height))
      x += width
    }
  }
}

/// Lies behind the tabs and turns a vertical scroll of the mouse wheel or the trackpad over them
/// into a horizontal one (`onMouseWheel` of the Electron dock). A horizontal scroll is the scroll
/// view's own.
struct DockWheelProbe: NSViewRepresentable {
  let scroll: (Double) -> Void

  func makeNSView(context: Context) -> ProbeView { ProbeView() }

  func updateNSView(_ view: ProbeView, context: Context) { view.scroll = scroll }

  static func dismantleNSView(_ view: ProbeView, coordinator: ()) { view.stop() }

  /// The points to scroll to the right for a scroll event, `nil` when the event is the scroll view's.
  static func delta(x: Double, y: Double, precise: Bool) -> Double? {
    guard abs(y) > abs(x) else { return nil }
    // A notch of a wheel counts in lines, which Chromium takes as 40 points.
    return -y * (precise ? 1 : 40)
  }

  final class ProbeView: NSView {
    var scroll: ((Double) -> Void)?
    private var monitor: Any?

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidMoveToWindow() {
      super.viewDidMoveToWindow()
      guard window != nil else { return stop() }
      guard monitor == nil else { return }
      monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
        // AppKit calls the handler on the main thread.
        nonisolated(unsafe) let current = event
        let handled = MainActor.assumeIsolated { self?.handle(current) ?? false }
        return handled ? nil : event
      }
    }

    func stop() {
      if let monitor { NSEvent.removeMonitor(monitor) }
      monitor = nil
    }

    private func handle(_ event: NSEvent) -> Bool {
      guard let window, event.window === window,
        bounds.contains(convert(event.locationInWindow, from: nil)),
        let delta = DockWheelProbe.delta(
          x: event.scrollingDeltaX, y: event.scrollingDeltaY, precise: event.hasPreciseScrollingDeltas)
      else { return false }
      scroll?(delta)
      return true
    }
  }
}
