/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation
import SidecarClient

/// What the shell shows of a catalog entity: its name and icon in the hotbar and in the header of
/// the cluster sidebar, and what a click on it opens.
public struct CatalogEntitySummary: Hashable, Sendable, Identifiable {
  public var uid: String
  public var name: String
  public var shortName: String?
  public var source: String?
  public var kind: String
  public var apiVersion: String
  public var phase: String?
  public var iconSrc: String?
  public var iconMaterial: String?
  public var iconBackground: String?
  /// The page a General entity opens.
  public var path: String?
  /// The address a WebLink entity opens.
  public var url: String?
  /// When the catalog last saw the entity, which orders the cluster search of the command palette.
  public var lastSeen: String?
  /// The entity as main sent it, for the views that show more of it, such as the catalog.
  public var json: JSONValue?

  public var id: String { uid }

  public init(
    uid: String, name: String, shortName: String? = nil, source: String? = nil, kind: String,
    apiVersion: String = "entity.k8slens.dev/v1alpha1", phase: String? = nil, iconSrc: String? = nil,
    iconMaterial: String? = nil, iconBackground: String? = nil, path: String? = nil, url: String? = nil,
    lastSeen: String? = nil,
    json: JSONValue? = nil
  ) {
    self.uid = uid
    self.name = name
    self.shortName = shortName
    self.source = source
    self.kind = kind
    self.apiVersion = apiVersion
    self.phase = phase
    self.iconSrc = iconSrc
    self.iconMaterial = iconMaterial
    self.iconBackground = iconBackground
    self.path = path
    self.url = url
    self.lastSeen = lastSeen
    self.json = json
  }

  /// Reads one entity of the `catalog:items` message, which carries the `toJSON()` of
  /// each entity with its `kind` and `apiVersion`. `nil` when the uid, the name or the kind is
  /// missing.
  public init?(json: JSONValue) {
    guard let metadata = json["metadata"], let uid = metadata["uid"]?.stringValue,
      let name = metadata["name"]?.stringValue, let kind = json["kind"]?.stringValue
    else { return nil }
    let spec = json["spec"]
    let icon = spec?["icon"]
    self.init(
      uid: uid, name: name, shortName: metadata["shortName"]?.stringValue,
      source: metadata["source"]?.stringValue, kind: kind,
      apiVersion: json["apiVersion"]?.stringValue ?? "", phase: json["status"]?["phase"]?.stringValue,
      iconSrc: icon?["src"]?.stringValue, iconMaterial: icon?["material"]?.stringValue,
      iconBackground: icon?["background"]?.stringValue, path: spec?["path"]?.stringValue,
      url: spec?["url"]?.stringValue, lastSeen: metadata["lastSeen"]?.stringValue, json: json)
  }

  public var isCluster: Bool { kind == "KubernetesCluster" }

  /// Whether the cluster is connected, which the hotbar shows with a light.
  public var isConnected: Bool { isCluster && phase == "connected" }

  /// The initials of the avatar.
  public var displayShortName: String {
    if let shortName, !shortName.isEmpty { return shortName }
    return EntityAvatarStyle.defaultShortName(for: name)
  }

  /// The entity as a hotbar cell stores it.
  public var hotbarEntity: HotbarItem.Entity {
    HotbarItem.Entity(uid: uid, name: name, source: source, shortName: displayShortName)
  }

  /// The tooltip of the hotbar icon: the name, and the source in parentheses when there is one.
  public var hotbarTooltip: String {
    if let source, !source.isEmpty { "\(name) (\(source))" } else { name }
  }

  /// What a click on the entity does, as `onRun` of its category does in the Electron app.
  public enum RunAction: Equatable, Sendable {
    case navigate(ShellRoute)
    case openURL(URL)
    /// The category belongs to an extension, which runs the entity.
    case delegate
  }

  public var runAction: RunAction {
    switch kind {
    case "KubernetesCluster":
      return .navigate(.cluster(id: uid))
    case "General":
      return path.map { .navigate(ShellRoute(path: $0) ?? .home) } ?? .delegate
    case "WebLink":
      return url.flatMap(URL.init(string:)).map(RunAction.openURL) ?? .delegate
    default:
      return .delegate
    }
  }
}
