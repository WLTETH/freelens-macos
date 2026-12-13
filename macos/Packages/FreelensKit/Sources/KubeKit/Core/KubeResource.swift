/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation

/// Where the objects of one kind live in the Kubernetes API, as `createKubeApiURL`
/// of `packages/kube-api` builds it.
public struct KubeResource: Sendable, Hashable {
  /// `/api` for the core group, `/apis` for the others.
  public let apiPrefix: String
  /// Empty for the core group.
  public let group: String
  public let version: String
  /// The plural resource name, such as `pods`.
  public let plural: String
  /// The kind of the objects, such as `Pod`. The items of a list carry none.
  public let kind: String
  public let isNamespaced: Bool

  public init(group: String, version: String, plural: String, kind: String, isNamespaced: Bool) {
    apiPrefix = group.isEmpty ? "/api" : "/apis"
    self.group = group
    self.version = version
    self.plural = plural
    self.kind = kind
    self.isNamespaced = isNamespaced
  }

  var apiVersionWithGroup: String { group.isEmpty ? version : "\(group)/\(version)" }

  /// The path of the list, or of the list in `namespace`. An empty `namespace` means all.
  func collectionPath(namespace: String = "") -> String {
    var parts = [apiPrefix, apiVersionWithGroup]
    if isNamespaced, !namespace.isEmpty { parts += ["namespaces", Self.segment(namespace)] }
    parts.append(plural)
    return parts.joined(separator: "/")
  }

  /// The path of one object. A namespaced kind falls back to `default`, as the TypeScript does.
  func objectPath(name: String, namespace: String?) -> String {
    var parts = [apiPrefix, apiVersionWithGroup]
    if isNamespaced {
      parts += ["namespaces", Self.segment(namespace.flatMap { $0.isEmpty ? nil : $0 } ?? "default")]
    }
    parts += [plural, Self.segment(name)]
    return parts.joined(separator: "/")
  }

  /// `apiBase` of the TypeScript `KubeApi`: the path of the list of all namespaces.
  var apiBase: String { collectionPath() }

  /// The path a create posts to: the collection of `namespace`, `default` for a namespaced kind
  /// without one, as `formatUrlForNotListing` does. (`collectionPath` treats an empty namespace as all.)
  func createPath(namespace: String?) -> String {
    var parts = [apiPrefix, apiVersionWithGroup]
    if isNamespaced {
      parts += ["namespaces", Self.segment(namespace.flatMap { $0.isEmpty ? nil : $0 } ?? "default")]
    }
    parts.append(plural)
    return parts.joined(separator: "/")
  }

  /// The `metadata.selfLink` the TypeScript fills in when the API server sends none
  /// (`ensureMetadataSelfLink`): the path of the object, with its namespace if it has one.
  public func selfLink(name: String, namespace: String?) -> String {
    var parts = [apiPrefix, apiVersionWithGroup]
    if let namespace, !namespace.isEmpty { parts += ["namespaces", namespace] }
    parts += [plural, name]
    return parts.joined(separator: "/")
  }

  private static let segmentAllowed: CharacterSet = {
    var set = CharacterSet.alphanumerics
    set.insert(charactersIn: "-._~")
    return set
  }()

  static func segment(_ value: String) -> String {
    value.addingPercentEncoding(withAllowedCharacters: segmentAllowed) ?? value
  }
}

/// The query parameters of `KubeApiQueryParams`.
public struct KubeQuery: Sendable, Hashable {
  public var limit: Int?
  public var `continue`: String?
  public var resourceVersion: String?
  public var labelSelector: [String] = []
  public var fieldSelector: [String] = []
  public var timeoutSeconds: Int?
  public var watch = false
  /// Only a delete sends it.
  public var propagationPolicy: String?

  public init(
    limit: Int? = nil, continue token: String? = nil, resourceVersion: String? = nil,
    labelSelector: [String] = [], fieldSelector: [String] = [], timeoutSeconds: Int? = nil,
    watch: Bool = false, propagationPolicy: String? = nil
  ) {
    self.limit = limit
    self.continue = token
    self.resourceVersion = resourceVersion
    self.labelSelector = labelSelector
    self.fieldSelector = fieldSelector
    self.timeoutSeconds = timeoutSeconds
    self.watch = watch
    self.propagationPolicy = propagationPolicy
  }

  /// The query string without the `?`, parameters in a fixed order.
  var queryString: String {
    var items: [(String, String)] = []
    if let limit { items.append(("limit", String(limit))) }
    if let token = `continue` { items.append(("continue", token)) }
    if let resourceVersion { items.append(("resourceVersion", resourceVersion)) }
    if !labelSelector.isEmpty { items.append(("labelSelector", labelSelector.joined(separator: ","))) }
    if !fieldSelector.isEmpty { items.append(("fieldSelector", fieldSelector.joined(separator: ","))) }
    if let timeoutSeconds { items.append(("timeoutSeconds", String(timeoutSeconds))) }
    if watch { items.append(("watch", "1")) }
    if let propagationPolicy { items.append(("propagationPolicy", propagationPolicy)) }
    return items.map { "\($0.0)=\(KubeResource.segment($0.1))" }.joined(separator: "&")
  }
}
