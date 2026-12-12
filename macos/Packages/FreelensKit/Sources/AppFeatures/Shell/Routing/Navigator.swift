/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Observation

/// The page the main window shows and the history of the pages before and after it, as the
/// history of the Electron window keeps them for Back and Forward.
@MainActor
@Observable
public final class Navigator {
  public private(set) var current: ShellRoute
  private var backStack: [ShellRoute] = []
  private var forwardStack: [ShellRoute] = []

  public init(start: ShellRoute = .home) {
    current = start
  }

  public var canGoBack: Bool { !backStack.isEmpty }
  public var canGoForward: Bool { !forwardStack.isEmpty }

  /// Opens `route` as a new page of the history, which drops the pages after the current one.
  public func navigate(to route: ShellRoute) {
    backStack.append(current)
    forwardStack.removeAll()
    current = route
  }

  /// Opens the page of `path`, or the welcome page when no route has the path, as the Electron
  /// app redirects an unknown path.
  public func navigate(toPath path: String) {
    navigate(to: ShellRoute(path: path) ?? .home)
  }

  /// Opens another page of a cluster without leaving its frame. A path under `/extension/` opens
  /// the page of an extension in that cluster.
  public func navigate(toClusterPage page: String, in clusterId: String) {
    if let extensionPage = ExtensionPageRoute(path: page) {
      navigate(to: .extensionPage(extensionPage, clusterId: clusterId))
    } else {
      navigate(to: .cluster(id: clusterId, page: page))
    }
  }

  public func goBack() {
    guard let previous = backStack.popLast() else { return }
    forwardStack.append(current)
    current = previous
  }

  public func goForward() {
    guard let next = forwardStack.popLast() else { return }
    backStack.append(current)
    current = next
  }

  /// Opens the welcome page, unless it is open already.
  public func goHome() {
    guard !current.isHome else { return }
    navigate(to: .home)
  }
}
