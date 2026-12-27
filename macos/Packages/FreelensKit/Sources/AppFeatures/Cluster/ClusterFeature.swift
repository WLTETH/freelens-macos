/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import DesignSystem
import Foundation
import KubeKit
import SidecarClient
import SwiftUI

/// The frame of a cluster in the window: connecting it, the sidebar menu, the overview, and the
/// selection of namespaces. Create one, `install` it in the shell, and call `connect` and
/// `disconnect` as the sidecar comes and goes.
@MainActor
public final class ClusterFeature {
  public let frame: ClusterFrameModel
  /// The pages of the kinds of objects, and the actions other features add to their menus.
  public let resources: ClusterResources
  private let shell: ShellModel

  public init(shell: ShellModel, defaults: UserDefaults = .standard) {
    self.shell = shell
    frame = ClusterFrameModel(defaults: defaults)
    resources = ClusterResources(notifications: shell.notifications, defaults: defaults)
  }

  /// Puts the pages and the sidebar of a cluster in the shell. This feature comes before the others:
  /// it shows the status of a cluster that is not ready, and it leaves the pages of a ready
  /// cluster to the features that show them.
  public func install() {
    shell.pageProviders.insert(ClusterPageProvider(frame: frame, resources: resources), at: 0)
    frame.openEntitySettings = { [weak shell] id, tab in
      shell?.navigator.navigate(to: .entitySettings(entityId: id, tab: tab))
    }
    frame.openObject = { [frame, resources] target, clusterId in
      guard let session = frame.session(for: clusterId) else { return }
      let link = target.selfLink ?? resources.link(of: target, in: session)?.path
      if let link { session.detailsLink = session.detailsLink == link ? nil : link }
    }
    frame.attach(to: shell)
    shell.dock = DockCenter(shell: shell, frame: frame, resources: resources)
    shell.builtInClusterSidebarItems = { [frame, weak shell] clusterId in
      shell.map { ClusterPageProvider.builtInItems(frame: frame, model: $0, clusterId: clusterId) } ?? []
    }
  }

  /// The sidecar is ready. `proxy` carries the requests to the API of the clusters.
  public func connect(messaging: any ShellMessaging, proxy: ProxyClient?) {
    frame.connect(messaging: messaging, proxy: proxy)
    Task { [resources] in await resources.connect(to: messaging) }
  }

  public func disconnect() {
    frame.disconnect()
  }
}

/// Shows the status of a cluster that is not ready, the overview of one that is, and the
/// sidebar of a cluster.
@MainActor
struct ClusterPageProvider: ShellPageProvider {
  let frame: ClusterFrameModel
  let resources: ClusterResources

  func content(for route: ShellRoute, model: ShellModel) -> AnyView? {
    guard let clusterId = route.clusterId else { return nil }
    guard frame.isReady(clusterId) else {
      return AnyView(ClusterStatusView(frame: frame, clusterId: clusterId))
    }
    guard let page = frame.page(for: route) else { return nil }
    let session = frame.session(for: clusterId)
    let context = session.map { session in
      ResourceContext(clusterId: clusterId, page: page, session: session, frame: frame, resources: resources) {
        [weak model] path in
        model?.navigator.navigate(toClusterPage: path, in: clusterId)
      }
    }
    if page == ClusterSidebarMenu.overviewPath {
      let overview = ClusterOverviewView(frame: frame, clusterId: clusterId)
      guard let context else { return AnyView(overview.id(clusterId)) }
      // The warnings open the details of their objects over the overview.
      return host(AnyView(overview.id(page)), context: context)
    }
    // A page of an extension is the extension's own, even at a path a feature also has.
    if case .extensionPage = route { return nil }
    guard let context, let resourcePage = resources.page(for: page) else { return nil }
    return host(AnyView(resourcePage.content(context).id(resourcePage.path)), context: context)
  }

  /// The page in the frame that shows the details panel. The frame stays while the user moves
  /// between the pages of the cluster, so that it closes the details on the way; a new session, after
  /// the sidecar connects again, starts it again with its stores.
  private func host(_ content: AnyView, context: ResourceContext) -> AnyView {
    AnyView(
      ResourcePageHost(context: context, content: content)
        .id(ResourcePageID(clusterId: context.clusterId, session: ObjectIdentifier(context.session))))
  }

  func sidebar(for route: ShellRoute, model: ShellModel) -> AnyView? {
    guard let clusterId = route.clusterId else { return nil }
    return AnyView(
      ClusterSidebarView(
        model: model, clusterId: clusterId,
        builtInItems: { [frame, weak model] in
          guard let model else { return [] }
          return Self.builtInItems(frame: frame, model: model, clusterId: clusterId)
        }))
  }

  /// The core items of the sidebar of a cluster.
  static func builtInItems(frame: ClusterFrameModel, model: ShellModel, clusterId: String) -> [SidebarItemRegistration] {
    let route = model.navigator.current
    let isReady = frame.isReady(clusterId)
    let state = isReady ? frame.state(of: clusterId) : nil
    let page = frame.page(for: route)
    let open: @MainActor (String) -> Void = { path in model.navigator.navigate(toClusterPage: path, in: clusterId) }
    let menu = ClusterSidebarMenu.registrations(
      state: state, page: page, savedOrder: frame.savedMenuOrder, open: open)
    // The custom resources of the cluster, under Custom Resources.
    guard isReady, let state, let session = frame.session(for: clusterId) else { return menu }
    return menu
      + CustomResourceSidebar.registrations(
        entries: session.customResources.entries(known: state.knownResources), state: state, page: page, open: open)
  }
}

/// The identity of a page of resources: its cluster and the session that it watches the stores of.
struct ResourcePageID: Hashable {
  let clusterId: String
  let session: ObjectIdentifier
}

extension ClusterFrameModel {
  /// The page of the cluster that a route shows: its own path, or the start page of the cluster
  /// when it has none (`start-url.injectable.ts`). `nil` for a route outside a cluster.
  public func page(for route: ShellRoute) -> String? {
    guard let clusterId = route.clusterId else { return nil }
    if case .extensionPage = route { return route.clusterPage }
    return route.clusterPage ?? ClusterSidebarMenu.startPage(for: state(of: clusterId))
  }
}

extension ClusterFrameModel {
  /// The control that selects the namespaces of a cluster, for the header of a list of namespaced
  /// objects. It shows nothing until the cluster has a session.
  @ViewBuilder public func namespaceSelector(for clusterId: String) -> some View {
    if let session = session(for: clusterId) {
      NamespaceSelectorView(selection: session.selection)
    }
  }
}
