/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import DesignSystem
import SwiftUI

/// The width the sidebar of a page has until the user resizes it, and its limits.
public enum ShellSidebarWidth {
  public static let `default`: Double = 200
  public static let minimum: Double = 150
  public static let maximum: Double = 400

  /// The width to keep after a resize, or `nil` when it is outside the limits.
  public static func kept(_ width: Double) -> Double? {
    (minimum...maximum).contains(width) ? width.rounded() : nil
  }
}

/// The main window: the hotbar and the sidebar of the page on the leading side, the page, and the
/// status bar. The toolbar has Home, Back and Forward, then the items of extensions.
///
/// The toolbar and the sidebar column are the system ones, so they take Liquid Glass; the page and
/// the status bar do not.
public struct AppShellView: View {
  let model: ShellModel
  @State private var sidebarEdge = SplitViewEdge(side: .trailing)
  @State private var widthRestore = SidebarWidthRestore()
  @State private var showsHiddenHotbar = false
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  public init(model: ShellModel) {
    self.model = model
  }

  /// The width of the hotbar and its divider, when the hotbar shows.
  static func fixedWidth(showsHotbar: Bool) -> Double {
    showsHotbar ? hotbarWidth + 1 : 0
  }

  public var body: some View {
    let route = model.navigator.current
    let pageSidebar = sidebar(for: route)
    let showsHotbar = !model.hotbarAutoHide
    let fixedWidth = Self.fixedWidth(showsHotbar: showsHotbar)
    let scope = SidebarStorage.scope(for: route)
    let sidebarWidth = model.sidebarStorage.state(for: scope).width

    let dockFillsWindow = model.dock?.fillsWindow(route: route) ?? false
    let showsColumn = (showsHotbar || pageSidebar != nil) && !dockFillsWindow

    NavigationSplitView(columnVisibility: .constant(showsColumn ? .all : .detailOnly)) {
      HStack(spacing: 0) {
        if showsHotbar {
          HotbarView(model: model)
        }
        if let pageSidebar {
          if showsHotbar {
            Divider()
          }
          pageSidebar
            .frame(maxWidth: .infinity)
            .onGeometryChange(for: Double.self) { Double($0.size.width) } action: { width in
              if widthRestore.mayRecord(for: scope), let kept = ShellSidebarWidth.kept(width) {
                model.sidebarStorage.setWidth(kept, for: scope)
              }
            }
            // Each cluster has a sidebar of its own, as each cluster frame has its own storage.
            .id(scope)
            .onAppear { restoreSidebarWidth(fixedWidth + sidebarWidth, scope: scope) }
            .onDisappear { widthRestore.end(scope: scope) }
        }
      }
      .background { SplitViewProbe(edge: sidebarEdge) }
      // The Electron app has no way to hide the hotbar and the sidebar.
      .toolbar(removing: .sidebarToggle)
      .navigationSplitViewColumnWidth(
        min: fixedWidth + (pageSidebar == nil ? 0 : ShellSidebarWidth.minimum),
        ideal: fixedWidth + (pageSidebar == nil ? 0 : sidebarWidth),
        max: fixedWidth + (pageSidebar == nil ? 0 : ShellSidebarWidth.maximum))
      .onAppear {
        // A double-click on the edge of the sidebar sets its default width back, as in the
        // Electron app.
        sidebarEdge.onDividerDoubleClick = { [sidebarEdge] in
          guard sidebar(for: model.navigator.current) != nil else { return }
          model.sidebarStorage.setWidth(
            ShellSidebarWidth.default, for: SidebarStorage.scope(for: model.navigator.current))
          // Read the hotbar setting now: it can change after the window appears.
          let fixedWidth = Self.fixedWidth(showsHotbar: !model.hotbarAutoHide)
          sidebarEdge.setWidth(fixedWidth + ShellSidebarWidth.default)
        }
      }
    } detail: {
      Group {
        docked(route)
          .safeAreaInset(edge: .bottom, spacing: 0) {
            StatusBarView(model: model)
          }
      }
      .zoomed(model.zoom)
    }
    .toolbar { toolbarContent(route: route) }
    .navigationTitle(route.title)
    .overlay(alignment: .leading) { hiddenHotbar }
    .background {
      ForEach(model.rootComponents.indices, id: \.self) { index in
        model.rootComponents[index]()
      }
    }
    .onContinuousHover { phase in
      followPointer(phase)
    }
    .notificationsOverlay(model.notifications)
    .commandPalette(model.commandPalette)
    .frame(minWidth: 700, minHeight: 500)
    .onChange(of: route, initial: true) {
      model.updateActiveEntity()
    }
    .onChange(of: model.hotbarAutoHide) {
      showsHiddenHotbar = false
    }
    // The column keeps the width of the previous sidebar until the new one is restored.
    .onChange(of: scope) {
      widthRestore.switchScope(to: scope)
    }
  }

  @ToolbarContentBuilder
  private func toolbarContent(route: ShellRoute) -> some ToolbarContent {
    ToolbarItemGroup(placement: .navigation) {
      Button {
        model.navigator.goHome()
      } label: {
        Label("Home", systemImage: "house")
      }
      .help("Home")
      .disabled(route.isHome)

      Button {
        model.navigator.goBack()
      } label: {
        Label("Back", systemImage: "chevron.backward")
      }
      .help("Back")
      .disabled(!model.navigator.canGoBack)

      Button {
        model.navigator.goForward()
      } label: {
        Label("Forward", systemImage: "chevron.forward")
      }
      .help("Forward")
      .disabled(!model.navigator.canGoForward)
    }

    let items = model.topBarItems.filter(\.isShown).sorted { $0.orderNumber < $1.orderNumber }
    if !items.isEmpty {
      ToolbarItemGroup(placement: .primaryAction) {
        ForEach(items) { item in
          item.content()
        }
      }
    }
  }

  /// The hotbar while it hides: it slides in over the page when the pointer reaches the leading
  /// edge of the window.
  @ViewBuilder private var hiddenHotbar: some View {
    if model.hotbarAutoHide, showsHiddenHotbar {
      HotbarView(model: model)
        .glassEffect(.regular, in: .rect(cornerRadius: 12))
        .padding(.vertical, 8)
        .padding(.leading, 4)
        .transition(reduceMotion ? .opacity : .move(edge: .leading))
    }
  }

  /// Shows the hidden hotbar when the pointer is within 10 points of the leading edge, and hides it
  /// when the pointer goes 10 points past the hotbar or leaves the window.
  private func followPointer(_ phase: HoverPhase) {
    guard model.hotbarAutoHide else { return }
    let shows: Bool
    switch phase {
    case .active(let location):
      if location.x <= 10 {
        shows = true
      } else if location.x > hotbarWidth + 10 {
        shows = false
      } else {
        return
      }
    case .ended:
      shows = false
    }
    guard shows != showsHiddenHotbar else { return }
    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.3)) {
      showsHiddenHotbar = shows
    }
  }

  private func restoreSidebarWidth(_ columnWidth: Double, scope: String) {
    widthRestore.begin(scope: scope)
    Task { @MainActor in
      sidebarEdge.setWidth(columnWidth)
      await Task.yield()
      widthRestore.finish(scope: scope, current: SidebarStorage.scope(for: model.navigator.current))
    }
  }

  private func sidebar(for route: ShellRoute) -> AnyView? {
    for provider in model.pageProviders {
      if let view = provider.sidebar(for: route, model: model) {
        return view
      }
    }
    if let clusterId = route.clusterId {
      return AnyView(ClusterSidebarView(model: model, clusterId: clusterId))
    }
    return nil
  }

  /// The page with the dock of its cluster below it.
  private func docked(_ route: ShellRoute) -> AnyView {
    let page = AnyView(content(for: route).frame(maxWidth: .infinity, maxHeight: .infinity))
    return model.dock?.frame(page, route: route) ?? page
  }

  @ViewBuilder
  private func content(for route: ShellRoute) -> some View {
    if let view = model.pageProviders.lazy.compactMap({ $0.content(for: route, model: self.model) }).first {
      view
    } else {
      let title = route.clusterId.flatMap { model.entities[$0]?.name } ?? route.title
      ContentUnavailableView(title, systemImage: Self.symbol(for: route))
    }
  }

  private static func symbol(for route: ShellRoute) -> String {
    switch route {
    case .welcome: "house"
    case .catalog: "list.bullet"
    case .addCluster: "plus"
    case .cluster: "helm"
    case .entitySettings: "gearshape"
    case .extensions: "puzzlepiece.extension"
    case .preferences: "gearshape"
    case .terminal: "terminal"
    case .licenses: "doc.text"
    case .extensionPage: "puzzlepiece.extension"
    }
  }
}
