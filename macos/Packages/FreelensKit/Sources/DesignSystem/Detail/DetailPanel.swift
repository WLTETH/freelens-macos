/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import AppKit
import SwiftUI

/// The detail panel of the selected object, shown at the trailing edge of the window.
///
/// The title heads the content with a button that copies the object name. The actions and the
/// close button sit in the toolbar of the panel, so they float on glass above the content. Escape
/// closes the panel, also while the focus is in the list. The user can resize it, and `.detailPanel` keeps the width.
public struct DetailPanel<Content: View>: View {
  let title: String
  let actions: [ObjectMenuItem]
  let onClose: () -> Void
  let content: Content

  public init(
    title: String, actions: [ObjectMenuItem] = [], onClose: @escaping () -> Void,
    @ViewBuilder content: () -> Content
  ) {
    self.title = title
    self.actions = actions
    self.onClose = onClose
    self.content = content()
  }

  /// The part of a title such as "Pod: nginx" that names the object, which the copy button copies.
  nonisolated public static func textToCopy(from title: String) -> String {
    guard let colon = title.firstIndex(of: ":") else {
      return title.trimmingCharacters(in: .whitespaces)
    }
    let name = title[title.index(after: colon)...]
    return (name.isEmpty ? title : String(name)).trimmingCharacters(in: .whitespaces)
  }

  public var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 0) {
        DetailTitle(title: title)
          .padding(.bottom, 8)
        content
      }
      .padding(.horizontal, 20)
      .padding(.vertical, 16)
      .frame(maxWidth: .infinity, alignment: .leading)
    }
    .onExitCommand(perform: onClose)
    .toolbar {
      ToolbarItemGroup(placement: .primaryAction) {
        ObjectMenu(items: actions, style: .toolbar)
      }
      ToolbarItem(placement: .primaryAction) {
        Button(action: onClose) {
          Label("Close", systemImage: "xmark")
        }
        .help("Close")
      }
    }
  }
}

struct DetailTitle: View {
  let title: String
  @State private var didCopy = false
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    HStack(alignment: .firstTextBaseline, spacing: 8) {
      Text(title)
        .font(.title3.weight(.semibold))
        .textSelection(.enabled)
        .accessibilityAddTraits(.isHeader)
      if !title.isEmpty {
        Button {
          NSPasteboard.general.clearContents()
          NSPasteboard.general.setString(DetailPanel<EmptyView>.textToCopy(from: title), forType: .string)
          didCopy = true
          AccessibilityNotification.Announcement("Copied").post()
        } label: {
          Label(didCopy ? "Copied" : "Copy", systemImage: didCopy ? "checkmark" : "doc.on.doc")
            .labelStyle(.iconOnly)
            .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
        }
        .buttonStyle(.borderless)
        .help(didCopy ? "Copied" : "Copy")
        .task(id: didCopy) {
          guard didCopy else { return }
          try? await Task.sleep(for: .seconds(3))
          didCopy = false
        }
      }
    }
  }
}

/// The width the detail panel opens with, until the user resizes it.
public let defaultDetailPanelWidth: Double = 725

extension View {
  /// Shows a detail panel at the trailing edge while `isPresented` is true. The panel keeps the
  /// width the user drags it to in the user defaults under `widthKey`.
  public func detailPanel<Panel: View>(
    isPresented: Binding<Bool>, widthKey: String = "detailPanel.width",
    @ViewBuilder content: @escaping () -> Panel
  ) -> some View {
    modifier(StoredDetailPanelModifier(isPresented: isPresented, widthKey: widthKey, panel: content))
  }

  /// Shows a detail panel at the trailing edge while `isPresented` is true, with its width in a
  /// binding that the caller stores.
  ///
  /// The width changes only when the user drags the edge of the panel, not when a smaller window
  /// makes the panel narrower. A double-click on the edge sets it back to 725 points.
  public func detailPanel<Panel: View>(
    isPresented: Binding<Bool>, width: Binding<Double>, @ViewBuilder content: @escaping () -> Panel
  ) -> some View {
    modifier(DetailPanelModifier(isPresented: isPresented, width: width, panel: content))
  }
}

struct StoredDetailPanelModifier<Panel: View>: ViewModifier {
  @Binding var isPresented: Bool
  let panel: () -> Panel
  @AppStorage private var width: Double

  init(isPresented: Binding<Bool>, widthKey: String, panel: @escaping () -> Panel) {
    _isPresented = isPresented
    self.panel = panel
    _width = AppStorage(wrappedValue: defaultDetailPanelWidth, widthKey)
  }

  func body(content: Content) -> some View {
    content.modifier(DetailPanelModifier(isPresented: $isPresented, width: $width, panel: panel))
  }
}

/// Tells a drag on the edge of the panel from a window resize that makes the panel narrower.
///
/// A drag changes the width of the panel while the width of the window content stays the same.
/// Both widths report themselves in any order during one layout pass, so the decision waits for
/// `decide()`, which runs after the pass.
struct PanelWidthTracker: Equatable {
  static let minimumWidth: CGFloat = 300
  /// No limit in practice: the window limits the panel.
  static let maximumWidth: CGFloat = 10_000

  private(set) var total: CGFloat?
  private var decidedTotal: CGFloat?
  private var candidate: CGFloat?

  mutating func totalChanged(_ width: CGFloat) {
    total = width
  }

  mutating func panelChanged(_ width: CGFloat) {
    candidate = width
  }

  /// The width to keep, or `nil` when the change came from the window or the panel just opened.
  mutating func decide() -> CGFloat? {
    defer {
      decidedTotal = total
      candidate = nil
    }
    guard let candidate, candidate >= Self.minimumWidth, let total, decidedTotal == total else {
      return nil
    }
    return candidate
  }

  /// The panel closed: the next opening is not a drag.
  mutating func reset() {
    decidedTotal = nil
    candidate = nil
  }
}

struct DetailPanelModifier<Panel: View>: ViewModifier {
  @Binding var isPresented: Bool
  @Binding var width: Double
  let panel: () -> Panel
  @State private var tracker = PanelWidthTracker()
  @State private var edge = SplitViewEdge()

  init(isPresented: Binding<Bool>, width: Binding<Double>, panel: @escaping () -> Panel) {
    _isPresented = isPresented
    _width = width
    self.panel = panel
  }

  func body(content: Content) -> some View {
    content
      // Escape closes the panel wherever the focus is in the window, as in the Electron app.
      .onExitCommand(perform: isPresented ? { isPresented = false } : nil)
      .inspector(isPresented: $isPresented) {
        panel()
          .background { SplitViewProbe(edge: edge) }
          .onAppear {
            // A double-click on the edge sets the default width back, as in the Electron app.
            edge.onDividerDoubleClick = {
              width = defaultDetailPanelWidth
              edge.setWidth(defaultDetailPanelWidth)
            }
          }
          .onDisappear { edge.onDividerDoubleClick = nil }
          .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { newWidth in
            tracker.panelChanged(newWidth)
            Task { @MainActor in decideWidth() }
          }
          // Last, so that no modifier above hides the width from the inspector, which then
          // keeps the system width. AppKit fails the layout with an infinite maximum.
          .inspectorColumnWidth(
            min: PanelWidthTracker.minimumWidth, ideal: width, max: PanelWidthTracker.maximumWidth)
      }
      .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { newTotal in
        tracker.totalChanged(newTotal)
      }
      .onChange(of: isPresented) { _, presented in
        if !presented {
          tracker.reset()
        }
      }
  }

  private func decideWidth() {
    if let kept = tracker.decide(), isPresented {
      width = Double(kept)
    }
  }
}

/// Finds the split view that holds a view, to move one of its edges and to see double-clicks on
/// that edge.
///
/// The divider of a split view is only a few points wide, and AppKit takes the mouse-down on it
/// before SwiftUI sees it, so a SwiftUI gesture on the edge rarely gets the double-click. A local
/// event monitor sees the click first. It handles a double-click on the divider at the chosen edge
/// of the view and passes every other event on.
@MainActor
public final class SplitViewEdge {
  /// The edge of the view that has the divider.
  public enum Side: Sendable {
    /// The divider before the view, as for a panel at the trailing edge of the window.
    case leading
    /// The divider after the view, as for a sidebar.
    case trailing
  }

  /// How far from the divider a double-click still counts, on each side.
  nonisolated public static let dividerSlop: CGFloat = 4

  public let side: Side

  weak var probe: NSView? {
    didSet { updateMonitor() }
  }

  /// Runs on a double-click on the divider at `side` of the view.
  public var onDividerDoubleClick: (() -> Void)? {
    didSet { updateMonitor() }
  }

  private var monitor: Any?

  public init(side: Side = .leading) {
    self.side = side
  }

  isolated deinit {
    if let monitor {
      NSEvent.removeMonitor(monitor)
    }
  }

  /// Moves the divider at `side` of the view, so that the view gets `width` points.
  ///
  /// With Liquid Glass, the panels float over the content, so the edge of the view is the
  /// position of the divider.
  public func setWidth(_ width: Double) {
    guard let (split, divider) = splitView() else { return }
    switch side {
    case .leading:
      split.setPosition(split.bounds.width - CGFloat(width), ofDividerAt: divider)
    case .trailing:
      split.setPosition(split.arrangedSubviews[divider].frame.minX + CGFloat(width), ofDividerAt: divider)
    }
  }

  /// The split view that holds the probe, and the index of the divider at `side` of the arranged
  /// subview that holds it.
  private func splitView() -> (NSSplitView, Int)? {
    var child: NSView? = probe
    while let view = child, let parent = view.superview {
      if let split = parent as? NSSplitView, let index = split.arrangedSubviews.firstIndex(of: view) {
        switch side {
        case .leading where index > 0: return (split, index - 1)
        case .trailing where index < split.arrangedSubviews.count - 1: return (split, index)
        default: break
        }
      }
      child = parent
    }
    return nil
  }

  /// The band around the edge of the view at `side`, `dividerSlop` wide on each side. The
  /// arranged subviews can overlap, as the panels float over the content with Liquid Glass, so
  /// the band follows the edge of the view rather than the gap between the two subviews.
  nonisolated static func dividerRect(
    side: Side, leadingFrame: NSRect, trailingFrame: NSRect, height: CGFloat
  ) -> NSRect {
    let edge = side == .leading ? trailingFrame.minX : leadingFrame.maxX
    return NSRect(x: edge - dividerSlop, y: 0, width: dividerSlop * 2, height: height)
  }

  private func updateMonitor() {
    let wanted = onDividerDoubleClick != nil && probe != nil
    if wanted, monitor == nil {
      monitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self] event in
        // AppKit calls a local monitor on the main thread with an event of the main thread.
        nonisolated(unsafe) let event = event
        let handled = MainActor.assumeIsolated { self?.handle(event) ?? false }
        return handled ? nil : event
      }
    } else if !wanted, let monitor {
      NSEvent.removeMonitor(monitor)
      self.monitor = nil
    }
  }

  /// Whether the event is a double-click on the divider at `side` of the view, which it then
  /// handles.
  private func handle(_ event: NSEvent) -> Bool {
    guard event.clickCount == 2, let action = onDividerDoubleClick, let probe, event.window === probe.window,
      let (split, divider) = splitView()
    else { return false }
    let rect = Self.dividerRect(
      side: side, leadingFrame: split.arrangedSubviews[divider].frame, trailingFrame: split.arrangedSubviews[divider + 1].frame,
      height: split.bounds.height)
    guard split.convert(rect, to: nil).contains(event.locationInWindow) else { return false }
    action()
    return true
  }
}

/// Puts a view into the view hierarchy, so that `edge` can find the split view around it.
public struct SplitViewProbe: NSViewRepresentable {
  let edge: SplitViewEdge

  public init(edge: SplitViewEdge) {
    self.edge = edge
  }

  public func makeNSView(context: Context) -> NSView {
    let view = NSView()
    edge.probe = view
    return view
  }

  public func updateNSView(_ nsView: NSView, context: Context) {
    edge.probe = nsView
  }
}

#Preview("Detail panel") {
  DetailPanel(title: "Pod: nginx-7c5d", onClose: {}) {
    DetailRow("Created", value: "3h ago (2026-12-12T14:02:11Z)")
    DetailRow("Name", value: "nginx-7c5d")
    DetailRow("Namespace", value: "default")
    DetailLabelsRow("Labels", labels: ["app=nginx", "pod-template-hash=7c5d", "tier=frontend"])
    DetailRow("Controlled By") { Text("ReplicaSet nginx-7c5d") }
    DetailRow("Status") {
      HStack(spacing: 8) {
        StatusBrick(.running, label: "nginx: running")
        StatusBrick(.waiting, label: "sidecar: waiting")
        Text("Running")
      }
    }
    DetailRow("Node", value: nil)
    DetailSectionTitle("Containers")
    DetailDisclosureRow("Arguments") {
      Text("--port=8080 --verbose").font(.body.monospaced())
    }
  }
  .frame(width: 520, height: 520)
}
