/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation
import SidecarClient

/// The state main keeps of a cluster, as `ClusterState` of `packages/core/src/common/cluster-types.ts`.
/// Main sends it on `initial-cluster-state-sync` and, after each change, on `cluster-state-sync`.
public struct ClusterState: Equatable, Sendable {
  /// Whether main can reach the cluster.
  public var online: Bool
  /// Whether the user has not asked to connect, or has disconnected.
  public var disconnected: Bool
  /// Whether the user may access the resources of the cluster.
  public var accessible: Bool
  /// Whether the cluster is in a usable state.
  public var ready: Bool
  public var isAdmin: Bool
  public var allowedNamespaces: [String]
  /// The resources the user may list, as `group/name` or, in the core group, `name`.
  public var resourcesToShow: Set<String>
  /// Every resource the API server of the cluster serves, from its discovery.
  public var knownResources: [KnownResource]
  public var isGlobalWatchEnabled: Bool

  /// One resource of the discovery of the cluster, as `KubeApiResource` of the Electron app.
  public struct KnownResource: Equatable, Sendable {
    public var kind: String
    /// Empty for the core group.
    public var group: String
    /// The version of the group that serves it.
    public var version: String
    public var apiName: String
    public var namespaced: Bool

    public init(kind: String, group: String, version: String, apiName: String, namespaced: Bool) {
      self.kind = kind
      self.group = group
      self.version = version
      self.apiName = apiName
      self.namespaced = namespaced
    }

    init?(json: JSONValue) {
      guard let apiName = json["apiName"]?.stringValue, let version = json["version"]?.stringValue else { return nil }
      self.init(
        kind: json["kind"]?.stringValue ?? "", group: json["group"]?.stringValue ?? "", version: version,
        apiName: apiName, namespaced: json["namespaced"] == .bool(true))
    }
  }

  public init(
    online: Bool = false, disconnected: Bool = true, accessible: Bool = false, ready: Bool = false,
    isAdmin: Bool = false, allowedNamespaces: [String] = [], resourcesToShow: Set<String> = [],
    knownResources: [KnownResource] = [], isGlobalWatchEnabled: Bool = false
  ) {
    self.online = online
    self.disconnected = disconnected
    self.accessible = accessible
    self.ready = ready
    self.isAdmin = isAdmin
    self.allowedNamespaces = allowedNamespaces
    self.resourcesToShow = resourcesToShow
    self.knownResources = knownResources
    self.isGlobalWatchEnabled = isGlobalWatchEnabled
  }

  /// Reads the `state` of a message. A missing field takes the value of a cluster that is not
  /// connected, as `Cluster` has it before the first state arrives.
  public init(json: JSONValue) {
    func strings(_ value: JSONValue?) -> [String] {
      guard case .array(let items) = value else { return [] }
      return items.compactMap(\.stringValue)
    }
    self.init(
      online: json["online"] == .bool(true), disconnected: json["disconnected"] != .bool(false),
      accessible: json["accessible"] == .bool(true), ready: json["ready"] == .bool(true),
      isAdmin: json["isAdmin"] == .bool(true), allowedNamespaces: strings(json["allowedNamespaces"]),
      resourcesToShow: Set(strings(json["resourcesToShow"])),
      knownResources: json["knownResources"].flatMap { value -> [KnownResource]? in
        guard case .array(let items) = value else { return nil }
        return items.compactMap(KnownResource.init(json:))
      } ?? [],
      isGlobalWatchEnabled: json["isGlobalWatchEnabled"] == .bool(true))
  }

  /// `Cluster.available`.
  public var isAvailable: Bool { accessible && !disconnected }

  /// Whether the cluster frame shows its pages: `ClusterView.isReady`.
  public var isReady: Bool { ready && isAvailable }

  /// `shouldShowResource` of the cluster frame: whether the user may list the resource.
  public func shows(apiName: String, group: String = "") -> Bool {
    resourcesToShow.contains(group.isEmpty ? apiName : "\(group)/\(apiName)")
  }
}

/// What the app takes from the `ClusterModel` of the cluster store.
public struct ClusterRecord: Equatable, Sendable {
  public var id: String
  public var contextName: String
  /// The namespaces the user limited the cluster to in its settings. Empty when there is no limit.
  public var accessibleNamespaces: [String]
  public var clusterName: String?
  /// `Cluster.version`: the detected version, `unknown` before it is known.
  public var version: String
  /// `Cluster.distribution`: the detected distribution, `unknown` before it is known.
  public var distribution: String

  public init(
    id: String, contextName: String = "", accessibleNamespaces: [String] = [], clusterName: String? = nil,
    version: String = "unknown", distribution: String = "unknown"
  ) {
    self.id = id
    self.contextName = contextName
    self.accessibleNamespaces = accessibleNamespaces
    self.clusterName = clusterName
    self.version = version
    self.distribution = distribution
  }

  /// `nil` when the model has no id.
  public init?(json: JSONValue) {
    guard let id = json["id"]?.stringValue, !id.isEmpty else { return nil }
    func text(_ value: JSONValue?) -> String? {
      switch value {
      case .string(let string): string.isEmpty ? nil : string
      case .number(let number): number.rounded() == number ? String(Int(number)) : String(number)
      case .bool(let flag): String(flag)
      default: nil
      }
    }
    var namespaces: [String] = []
    if case .array(let items) = json["accessibleNamespaces"] { namespaces = items.compactMap(\.stringValue) }
    self.init(
      id: id, contextName: json["contextName"]?.stringValue ?? "", accessibleNamespaces: namespaces,
      clusterName: json["preferences"]?["clusterName"]?.stringValue.flatMap { $0.isEmpty ? nil : $0 },
      version: text(json["metadata"]?["version"]) ?? "unknown",
      distribution: text(json["metadata"]?["distribution"]) ?? "unknown")
  }

  /// `Cluster.name`.
  public var name: String { clusterName ?? contextName }
}

/// One message of `cluster:<id>:connection-update`, as `KubeAuthUpdate` of the TypeScript.
public struct ClusterConnectionUpdate: Equatable, Sendable, Identifiable {
  public enum Level: String, Sendable {
    case info, warning, error
  }

  public let id = UUID()
  public var message: String
  public var level: Level

  public init(message: String, level: Level) {
    self.message = message
    self.level = level
  }

  /// Reads an event of the control channel: the list of the arguments of the broadcast, with the
  /// update first. `nil` when it is not an update, as the Electron app ignores it with a warning.
  public init?(event: JSONValue) {
    var json = event
    if case .array(let arguments) = event, let first = arguments.first { json = first }
    guard let message = json["message"]?.stringValue, let level = json["level"]?.stringValue.flatMap(Level.init)
    else { return nil }
    self.init(message: message, level: level)
  }

  public static func == (lhs: Self, rhs: Self) -> Bool { lhs.message == rhs.message && lhs.level == rhs.level }
}

/// The names of the channels of the cluster frame.
public enum ClusterChannels {
  /// Asks main to connect a cluster: `{ clusterId, force }` (`activateClusterChannel`).
  public static let activate = "activate-cluster"
  /// The state of every cluster (`initialClusterStatesChannel`).
  public static let initialStates = "initial-cluster-state-sync"
  /// A change of the state of one cluster (`clusterStateSyncChannel`).
  public static let stateSync = "cluster-state-sync"
  /// The address of the API server of a cluster (`clusterApiUrlChannel`).
  public static let apiUrl = "cluster-api-url"
  /// Tells main which cluster the window shows, or `null` for none (`clusterVisibilityChannel`).
  public static let visibility = "cluster-visibility"
  /// The core store with the clusters.
  public static let clusterStore = "lens-cluster-store"

  public static func connectionUpdate(_ clusterId: String) -> String {
    "cluster:\(clusterId):connection-update"
  }
}
