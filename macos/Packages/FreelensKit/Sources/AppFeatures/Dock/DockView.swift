/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import DesignSystem
import SwiftUI

/// What the Electron layout takes from the window besides the dock: the header of the page, its
/// margin and the tab bar of the dock.
private let reservedHeight: Double = 33 + 16 + 33
private let tabBarHeight: Double = 33

/// A page with the dock of its cluster below it. The page stays in place when the dock fills the
/// frame, so that it keeps its state.
struct DockFrame: View {
  let content: AnyView
  let store: DockStore?
  let confirm: ConfirmPresenter
  @State private var height: Double?

  var body: some View {
    let fills = store.map { $0.fullSize && $0.isOpen } ?? false
    VStack(spacing: 0) {
      content
        .frame(maxHeight: fills ? 0 : .infinity)
        .clipped()
        .accessibilityHidden(fills)
      if let store {
        DockView(store: store)
          .id(store.clusterId)
      }
    }
    .onGeometryChange(for: Double.self) { Double($0.size.height) } action: { height = $0 }
    // Also for the store of another cluster, which gets its limit while the size stays.
    .onChange(of: Limit(clusterId: store?.clusterId, height: height), initial: true) {
      if let height { store?.setMaxHeight(height - reservedHeight) }
    }
    .confirmDialog(confirm)
  }
}

/// What the height limit of a dock depends on.
private struct Limit: Equatable {
  var clusterId: String?
  var height: Double?
}

/// The dock: the resize edge, the tab bar and the content of the selected tab.
struct DockView: View {
  let store: DockStore
  @State private var dragStart: Double?

  var body: some View {
    VStack(spacing: 0) {
      Divider()
      DockTabBar(store: store)
        .frame(height: tabBarHeight)
        .background { Color.clear.glassEffect(.regular, in: .rect) }
        .overlay(alignment: .top) { resizeEdge }
        .zIndex(1)
      if store.isOpen, let tab = store.selectedTab {
        Divider()
        content(of: tab)
          .frame(maxWidth: .infinity)
          .frame(height: store.fullSize ? nil : store.shownHeight)
          .frame(maxHeight: store.fullSize ? .infinity : nil)
          .background(Color(nsColor: .textBackgroundColor))
          .clipped()
          .id(tab.id)
      }
    }
    .background { DockEventProbe(store: store, focusRequest: store.focusRequest) }
    .task(id: store.clusterId) { await store.load() }
    .accessibilityElement(children: .contain)
    .accessibilityLabel("Dock")
  }

  @ViewBuilder
  private func content(of tab: DockTab) -> some View {
    if let context = store.context, let kind = context.center.kind(for: tab) {
      kind.content(tab, context)
    } else {
      ContentUnavailableView(tab.title, systemImage: "rectangle.dashed", description: Text("This tab cannot be shown yet."))
    }
  }

  @ViewBuilder private var resizeEdge: some View {
    if !store.tabs.isEmpty {
      Color.clear
        .frame(height: 6)
        .contentShape(.rect)
        .pointerStyle(.rowResize)
        .offset(y: -3)
        .gesture(
          DragGesture(minimumDistance: 1, coordinateSpace: .global)
            .onChanged { value in
              if dragStart == nil {
                dragStart = store.shownHeight
                store.open()
              }
              store.resize(to: (dragStart ?? 0) - value.translation.height)
            }
            .onEnded { _ in
              dragStart = nil
              store.endResize()
            }
        )
        .accessibilityElement()
        .accessibilityLabel("Dock height")
        .accessibilityValue("\(Int(store.shownHeight)) points")
        .accessibilityAdjustableAction { direction in
          store.open()
          store.setHeight(store.shownHeight + (direction == .increment ? 20 : -20))
        }
    }
  }
}

/// The tabs, the "New tab" menu, and the full size and minimise buttons.
struct DockTabBar: View {
  let store: DockStore
  @State private var tabsWidth: Double = 0
  @State private var offset: Double = 0
  @State private var position = ScrollPosition()

  var body: some View {
    HStack(spacing: 8) {
      // The reader takes the width that is left, whatever the tabs in it need.
      GeometryReader { geometry in
        HStack(spacing: 8) {
          if !store.tabs.isEmpty { tabs(in: geometry.size.width) }
          newTabMenu
          Spacer(minLength: 0)
        }
      }
      if !store.tabs.isEmpty {
        button(
          store.fullSize ? "Exit full size mode" : "Fit to window",
          systemImage: store.fullSize ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right"
        ) { store.toggleFillSize() }
        button(store.isOpen ? "Minimize" : "Open", systemImage: store.isOpen ? "chevron.down" : "chevron.up") {
          store.toggle()
        }
      }
    }
    .padding(.horizontal, 10)
  }

  /// The tabs share the width, down to 120 points each; then they scroll.
  private func tabs(in width: Double) -> some View {
    let available = max(0, width - (store.context?.center.newTabItems.isEmpty == false ? 32 : 0))
    return ScrollViewReader { proxy in
      ScrollView(.horizontal) {
        DockTabRow(available: available) {
          ForEach(store.tabs) { tab in
            DockTabItem(store: store, tab: tab)
              .id(tab.id)
          }
        }
        .onGeometryChange(for: Double.self) { Double($0.size.width) } action: { tabsWidth = $0 }
      }
      .scrollIndicators(.never)
      .scrollPosition($position)
      .onScrollGeometryChange(for: Double.self) { Double($0.contentOffset.x) } action: { _, x in offset = x }
      .frame(width: min(tabsWidth, available), height: tabBarHeight)
      .background {
        DockWheelProbe { delta in
          position.scrollTo(x: min(max(0, offset + delta), max(0, tabsWidth - available)))
        }
      }
      // Also after a change of the size, so that the selected tab stays in sight.
      .onChange(of: [store.selectedTabId ?? "", "\(available)", "\(tabsWidth)"], initial: true) {
        if let id = store.selectedTabId { proxy.scrollTo(id) }
      }
      .accessibilityLabel("Dock tabs")
    }
  }

  @ViewBuilder private var newTabMenu: some View {
    if let context = store.context, !context.center.newTabItems.isEmpty {
      Menu {
        ForEach(context.center.newTabItems, id: \.title) { item in
          Button(item.title, systemImage: item.systemImage) { item.create(context) }
        }
      } label: {
        Label("New tab", systemImage: "plus")
          .labelStyle(.iconOnly)
      }
      .menuStyle(.borderlessButton)
      .menuIndicator(.hidden)
      .fixedSize()
      .help("New tab")
    }
  }

  private func button(_ title: String, systemImage: String, action: @escaping () -> Void) -> some View {
    Button(action: action) {
      Label(title, systemImage: systemImage)
        .labelStyle(.iconOnly)
        .frame(width: 20, height: 20)
        .contentShape(.rect)
    }
    .buttonStyle(.borderless)
    .help(title)
  }
}

/// One tab: its icon and title, the control of its kind and the close button.
struct DockTabItem: View {
  let store: DockStore
  let tab: DockTab
  @State private var isHovered = false

  var body: some View {
    let isSelected = store.selectedTabId == tab.id
    let context = store.context
    let kind = context?.center.kind(for: tab)
    HStack(spacing: 4) {
      Button {
        store.activate(tab.id)
      } label: {
        HStack(spacing: 6) {
          Image(systemName: kind?.systemImage ?? "rectangle.dashed")
            .accessibilityHidden(true)
          Text(tab.title)
            .lineLimit(1)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .contentShape(.rect)
      }
      .buttonStyle(.plain)
      .accessibilityAddTraits(isSelected ? .isSelected : [])
      if let context, let accessory = kind?.accessory {
        accessory(tab, context)
      }
      if !tab.pinned {
        Button {
          store.requestClose(tab.id)
        } label: {
          Label("Close \(tab.title)", systemImage: "xmark")
            .labelStyle(.iconOnly)
            .font(.caption)
            .frame(width: 16, height: 16)
            .contentShape(.rect)
        }
        .buttonStyle(.borderless)
        .help("Close ⌘+W")
        .opacity(isSelected || isHovered ? 1 : 0)
      }
    }
    .padding(.horizontal, 10)
    .frame(height: tabBarHeight)
    .foregroundStyle(isSelected && store.isOpen ? .primary : .secondary)
    .background(.quaternary.opacity((isSelected && store.isOpen) || isHovered ? 1 : 0))
    .overlay(alignment: .bottom) {
      if isSelected && store.isOpen {
        Rectangle()
          .fill(store.isFocused ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
          .frame(height: 2)
      }
    }
    .help(tab.title)
    .onHover { hovered in
      isHovered = hovered
      if hovered {
        store.hoveredTabId = tab.id
      } else if store.hoveredTabId == tab.id {
        store.hoveredTabId = nil
      }
    }
    .contextMenu { menu }
  }

  @ViewBuilder private var menu: some View {
    let index = store.tabs.firstIndex { $0.id == tab.id } ?? 0
    let isOnly = store.tabs.count == 1
    Button("Close") { store.requestClose(tab.id) }
    Button("Close all tabs") { store.closeAllTabs() }
      .disabled(isOnly)
    Button("Close other tabs") { store.closeOtherTabs(tab.id) }
      .disabled(isOnly)
    Button("Close tabs to the left") { store.closeTabsToTheLeft(tab.id) }
      .disabled(index == 0)
    Button("Close tabs to the right") { store.closeTabsToTheRight(tab.id) }
      .disabled(index == store.tabs.count - 1)
  }
}
