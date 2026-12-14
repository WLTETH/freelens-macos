/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation

/// A page of the main window, with the path the Electron app gives it.
///
/// The paths are those of the routes of the root frame in
/// `packages/core/src/common/front-end-routing/routes/` and
/// `packages/core/src/features/preferences/common/preferences-route.injectable.ts`. A cluster page
/// also carries the path of the page inside the cluster, such as `/pods`, which the Electron app
/// keeps in the frame of the cluster. A page of an extension keeps its query, which carries the
/// parameters of the page.
public enum ShellRoute: Hashable, Sendable {
  case welcome
  case catalog(group: String? = nil, kind: String? = nil)
  case addCluster
  case cluster(id: String, page: String? = nil)
  /// The settings of an entity. `tab` is the tab to open on, which the path does not carry.
  case entitySettings(entityId: String, tab: String? = nil)
  case extensions(tab: String? = nil)
  case preferences(tab: String? = nil)
  case terminal
  case licenses
  /// A page of an extension: a global page when `clusterId` is `nil`, else a page in the frame of
  /// that cluster.
  case extensionPage(ExtensionPageRoute, clusterId: String? = nil)

  /// The page the app opens on, and the one an unknown path goes to.
  public static let home = ShellRoute.welcome

  /// The route of a path such as `/catalog/entity.k8slens.dev/KubernetesCluster`, or `nil` when no
  /// route has the path. `/` is the welcome page, as in the Electron app. A query or a fragment is
  /// ignored, except the query of an extension page.
  public init?(path: String) {
    if let page = ExtensionPageRoute(path: path) {
      self = .extensionPage(page)
      return
    }
    var path = path
    if let end = path.firstIndex(where: { $0 == "?" || $0 == "#" }) {
      path = String(path[..<end])
    }
    let parts = path.split(separator: "/", omittingEmptySubsequences: true).map {
      String($0).removingPercentEncoding ?? String($0)
    }
    guard let first = parts.first else {
      self = .welcome
      return
    }
    let rest = Array(parts.dropFirst())

    switch (first, rest.count) {
    case ("welcome", 0): self = .welcome
    case ("catalog", 0...2): self = .catalog(group: rest.first, kind: rest.count > 1 ? rest[1] : nil)
    case ("add-cluster", 0): self = .addCluster
    case ("cluster", 1): self = .cluster(id: rest[0])
    case ("entity", 2) where rest[1] == "settings": self = .entitySettings(entityId: rest[0])
    case ("extensions", 0...1): self = .extensions(tab: rest.first)
    case ("preferences", 0...1): self = .preferences(tab: rest.first)
    case ("terminal", 0): self = .terminal
    case ("licenses", 0): self = .licenses
    default: return nil
    }
  }

  /// The path of the route in the root frame, as the Electron app builds it.
  public var path: String {
    switch self {
    case .welcome: "/welcome"
    case .catalog(let group, let kind): Self.build("catalog", group, group == nil ? nil : kind)
    case .addCluster: "/add-cluster"
    case .cluster(let id, _): Self.build("cluster", id)
    case .entitySettings(let entityId, _): Self.build("entity", entityId, "settings")
    case .extensions(let tab): Self.build("extensions", tab)
    case .preferences(let tab): Self.build("preferences", tab)
    case .terminal: "/terminal"
    case .licenses: "/licenses"
    case .extensionPage(let page, nil): page.path
    case .extensionPage(_, let clusterId?): Self.build("cluster", clusterId)
    }
  }

  /// The path of the page inside the frame of its cluster, such as `/pods`, if the route has one.
  public var clusterPage: String? {
    switch self {
    case .cluster(_, let page): page
    case .extensionPage(let page, _?): page.path
    default: nil
    }
  }

  /// The name of the page, for the window title and for VoiceOver.
  public var title: String {
    switch self {
    case .welcome: "Welcome"
    case .catalog: "Catalog"
    case .addCluster: "Add Cluster"
    case .cluster: "Cluster"
    case .entitySettings: "Settings"
    case .extensions: "Extensions"
    case .preferences: "Preferences"
    case .terminal: "Terminal"
    case .licenses: "Licenses"
    case .extensionPage: "Extension"
    }
  }

  /// The cluster whose frame shows the route, if any.
  public var clusterId: String? {
    switch self {
    case .cluster(let id, _): id
    case .extensionPage(_, let clusterId): clusterId
    default: nil
    }
  }

  /// Whether the route is the welcome page, where Home does nothing.
  public var isHome: Bool { self == .welcome }

  /// Whether the route is active for a link to `path`, as the Electron app matches a link that is
  /// not exact: the segments of `path` start the path of the route.
  public func matches(path other: String) -> Bool {
    let link = Self.segments(of: other)
    let own = Self.segments(of: path)
    return own.starts(with: link)
  }

  private static func segments(of path: String) -> [Substring] {
    let end = path.firstIndex { $0 == "?" || $0 == "#" } ?? path.endIndex
    return path[..<end].split(separator: "/", omittingEmptySubsequences: true)
  }

  private static let segmentAllowed: CharacterSet = {
    var allowed = CharacterSet.urlPathAllowed
    allowed.remove(charactersIn: "/")
    return allowed
  }()

  private static func build(_ parts: String?...) -> String {
    "/"
      + parts.compactMap { $0 }.map {
        $0.addingPercentEncoding(withAllowedCharacters: segmentAllowed) ?? $0
      }.joined(separator: "/")
  }
}
