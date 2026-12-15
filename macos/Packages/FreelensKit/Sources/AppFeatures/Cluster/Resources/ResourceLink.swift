/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation
import KubeKit

/// The parts of the self link of an object, such as `/apis/apps/v1/namespaces/default/deployments/web`.
/// The details panel of a cluster shows the object of a link, as the `kube-details` parameter of the
/// Electron app does.
public struct ResourceLink: Hashable, Sendable {
  /// `/api` for the core group, `/apis` for the others.
  public var apiPrefix: String
  /// Empty for the core group.
  public var group: String
  public var version: String
  public var plural: String
  public var namespace: String?
  public var name: String

  public init(apiPrefix: String, group: String, version: String, plural: String, namespace: String?, name: String) {
    self.apiPrefix = apiPrefix
    self.group = group
    self.version = version
    self.plural = plural
    self.namespace = namespace
    self.name = name
  }

  /// Reads a self link. `nil` when the path is not the path of one object.
  public init?(_ link: String) {
    let end = link.firstIndex { $0 == "?" || $0 == "#" } ?? link.endIndex
    let parts = link[..<end].split(separator: "/").map { String($0).removingPercentEncoding ?? String($0) }
    guard let prefix = parts.first else { return nil }
    let rest: ArraySlice<String>
    switch prefix {
    case "api" where parts.count >= 2:
      group = ""
      version = parts[1]
      rest = parts.dropFirst(2)
    case "apis" where parts.count >= 3:
      group = parts[1]
      version = parts[2]
      rest = parts.dropFirst(3)
    default:
      return nil
    }
    apiPrefix = "/\(prefix)"
    let items = Array(rest)
    if items.count == 4, items[0] == "namespaces" {
      namespace = items[1]
      plural = items[2]
      name = items[3]
    } else if items.count == 2 {
      namespace = nil
      plural = items[0]
      name = items[1]
    } else {
      return nil
    }
    guard !plural.isEmpty, !name.isEmpty else { return nil }
  }

  /// The link of an object of `resource`. A namespaced kind without a namespace uses `default`, as
  /// `formatUrlForNotListing` does; a cluster-wide kind leaves the namespace out.
  public init(resource: KubeResource, name: String, namespace: String?) {
    apiPrefix = resource.apiPrefix
    group = resource.group
    version = resource.version
    plural = resource.plural
    self.namespace = resource.isNamespaced ? (namespace.flatMap { $0.isEmpty ? nil : $0 } ?? "default") : nil
    self.name = name
  }

  /// `group/version`, or the version alone for the core group.
  public var apiVersion: String { group.isEmpty ? version : "\(group)/\(version)" }

  /// The link as a path.
  public var path: String {
    var parts = [apiPrefix, apiVersion]
    if let namespace { parts += ["namespaces", namespace] }
    parts += [plural, name]
    return parts.joined(separator: "/")
  }

  /// Whether the link names an object of `resource`: the same group and plural. The version does
  /// not count, as a cluster may serve the kind at another version than the model names.
  public func matches(_ resource: KubeResource) -> Bool {
    resource.group == group && resource.plural == plural
  }

  /// `lookupApiLink` of `ApiManager`: the link of the object a reference names, such as the owner of
  /// an object or the object of an event. A known kind with the same `kind` and `apiVersion` gives
  /// the link; else the plural is guessed from the kind. `nil` when the reference has no kind or name.
  ///
  /// - Parameters:
  ///   - parentNamespace: The namespace of the object that holds the reference, used when the
  ///     reference has none.
  ///   - resources: The kinds the app knows.
  public static func lookup(
    kind: String?, apiVersion: String?, name: String?, namespace: String?, parentNamespace: String?,
    resources: [KubeResource]
  ) -> ResourceLink? {
    guard let kind, !kind.isEmpty, let name, !name.isEmpty else { return nil }
    let apiVersion = apiVersion.flatMap { $0.isEmpty ? nil : $0 } ?? "v1"
    let namespace = namespace.flatMap { $0.isEmpty ? nil : $0 } ?? parentNamespace
    if let resource = resources.first(where: { $0.kind == kind && Self.apiVersion(of: $0) == apiVersion }) {
      return ResourceLink(resource: resource, name: name, namespace: namespace)
    }
    let plural = lowerAndPluralize(kind)
    let (group, version) = Self.split(apiVersion)
    for prefix in ["/apis", "/api"] {
      let link = ResourceLink(
        apiPrefix: prefix, group: group, version: version, plural: plural, namespace: namespace, name: name)
      if resources.contains(where: { $0.apiPrefix == prefix && link.matches($0) }) { return link }
    }
    return ResourceLink(
      apiPrefix: "/apis", group: group, version: version, plural: plural, namespace: namespace, name: name)
  }

  static func apiVersion(of resource: KubeResource) -> String {
    resource.group.isEmpty ? resource.version : "\(resource.group)/\(resource.version)"
  }

  private static func split(_ apiVersion: String) -> (group: String, version: String) {
    guard let slash = apiVersion.lastIndex(of: "/") else { return ("", apiVersion) }
    return (String(apiVersion[..<slash]), String(apiVersion[apiVersion.index(after: slash)...]))
  }

  /// `lowerAndPluralize` of `packages/utilities`: the plural of a kind, for a kind the app does not know.
  public static func lowerAndPluralize(_ kind: String) -> String {
    let lower = kind.lowercased()
    if lower.hasSuffix("y") { return String(lower.dropLast()) + "ies" }
    if ["s", "x", "z", "ch", "sh"].contains(where: lower.hasSuffix) { return lower + "es" }
    return lower + "s"
  }
}
