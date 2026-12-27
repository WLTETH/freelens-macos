/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import DesignSystem
import KubeKit
import SwiftUI

/// What a feature adds to the frame of a cluster: pages, which show at a path of the cluster such
/// as `/events`, and kinds, whose objects the details panel shows. A feature lists its
/// registrations in one value and adds that value to `ClusterResourcePages.all`.
@MainActor
public struct ClusterResourceRegistration {
  let pages: [ClusterResourcePage]
  let kinds: [AnyResourceKind]

  /// A page at `path`, such as `/events`. It also shows for the paths below it, such as
  /// `/helm/releases/default/web` for `/helm/releases`; `ResourceContext.page` has the full path.
  public static func page<Content: View>(
    _ path: String, @ViewBuilder content: @escaping @MainActor (ResourceContext) -> Content
  ) -> ClusterResourceRegistration {
    ClusterResourceRegistration(pages: [ClusterResourcePage(path: path) { AnyView(content($0)) }], kinds: [])
  }

  /// A kind whose objects the details panel shows, with no page of its own.
  public static func kind<T: KubeModel>(_ kind: ResourceKind<T>) -> ClusterResourceRegistration {
    ClusterResourceRegistration(pages: [], kinds: [AnyResourceKind(kind)])
  }

  /// The list of a kind at `path`, and the kind of the list for the details panel.
  public static func list<T: KubeModel>(_ path: String, _ list: ResourceList<T>) -> ClusterResourceRegistration {
    ClusterResourceRegistration(
      pages: [ClusterResourcePage(path: path) { AnyView(ResourceListPage(list: list, context: $0)) }],
      kinds: [AnyResourceKind(list.kind)])
  }
}

/// A page of the frame of a cluster.
@MainActor
struct ClusterResourcePage {
  let path: String
  let content: (ResourceContext) -> AnyView

  /// How well the page matches a path of the cluster: the number of its segments when they start
  /// the path, else `nil`.
  func match(_ page: String) -> Int? {
    let own = Self.segments(path)
    let other = Self.segments(page)
    return other.starts(with: own) ? own.count : nil
  }

  static func segments(_ path: String) -> [Substring] {
    let end = path.firstIndex { $0 == "?" || $0 == "#" } ?? path.endIndex
    return path[..<end].split(separator: "/")
  }
}

/// A kind with its type erased, for the details panel.
@MainActor
struct AnyResourceKind {
  let resource: KubeResource
  let details: (_ link: ResourceLink, _ context: ResourceContext) -> AnyView

  init<T: KubeModel>(_ kind: ResourceKind<T>) {
    resource = kind.resource
    details = { link, context in AnyView(ResourceDetails(kind: kind, link: link, context: context)) }
  }
}

/// What the pages, the details and the menus of a cluster work with.
@MainActor
public struct ResourceContext {
  public let clusterId: String
  /// The path of the page of the cluster that shows, such as `/events`.
  public let page: String
  public let session: ClusterSession
  public let frame: ClusterFrameModel
  public let resources: ClusterResources
  /// Goes to another page of the cluster, such as `/pods`.
  let navigate: @MainActor (String) -> Void

  public init(
    clusterId: String, page: String, session: ClusterSession, frame: ClusterFrameModel, resources: ClusterResources,
    navigate: @escaping @MainActor (String) -> Void
  ) {
    self.clusterId = clusterId
    self.page = page
    self.session = session
    self.frame = frame
    self.resources = resources
    self.navigate = navigate
  }

  public var clusterName: String { frame.name(of: clusterId) }
  public var confirm: ConfirmPresenter { resources.confirm }
  public var actions: ResourceActionSlots { resources.actions }

  /// Opens the details panel on the object of `link` (`showDetails`). A link of a kind the app does
  /// not know opens nothing, as in the Electron app.
  public func showDetails(_ link: String) {
    session.detailsLink = link
  }

  /// Opens the details of `link`, or closes them when they show it already (`toggleDetails`).
  public func toggleDetails(_ link: String) {
    session.detailsLink = session.detailsLink == link ? nil : link
  }

  public func hideDetails() {
    session.detailsLink = nil
  }

  /// Goes to a page of the cluster, such as `/pods`.
  public func navigate(toPage path: String) {
    navigate(path)
  }

  /// Selects `namespace` alone in the namespace filter (`filterByNamespace`).
  public func filterByNamespace(_ namespace: String) {
    session.selection.selectSingle(namespace)
  }

  /// The link of the object a reference names (`lookupApiLink`), such as the owner of an object or
  /// the object of an event.
  public func link(
    kind: String?, apiVersion: String?, name: String?, namespace: String? = nil, parentNamespace: String? = nil
  ) -> ResourceLink? {
    ResourceLink.lookup(
      kind: kind, apiVersion: apiVersion, name: name, namespace: namespace, parentNamespace: parentNamespace,
      resources: resources.knownResources(in: session, known: frame.state(of: clusterId).knownResources))
  }
}
