/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation
import SidecarClient

/// What a preference that can be cleared holds: nothing, `null` (cleared on purpose), or a text.
public enum StoredText: Equatable, Sendable {
  case unset
  case cleared
  case value(String)

  init(_ json: JSONValue?) {
    switch json {
    case nil: self = .unset
    case .some(.null): self = .cleared
    case .some(.string(let text)): self = .value(text)
    default: self = .unset
    }
  }

  var json: JSONValue? {
    switch self {
    case .unset: nil
    case .cleared: .null
    case .value(let text): .string(text)
    }
  }

  /// The text, or `nil` for both other states.
  public var text: String? {
    if case .value(let text) = self { text } else { nil }
  }
}

/// The Prometheus address of a cluster, as `prometheus` of `ClusterPreferences` in
/// `packages/core/src/common/cluster-types.ts` stores it.
public struct PrometheusAddress: Equatable, Sendable {
  public var namespace: String
  public var service: String
  public var port: Int
  public var prefix: String
  public var https: Bool?
  public var directUrl: String?
  public var bearerToken: String?

  public init(
    namespace: String, service: String, port: Int, prefix: String, https: Bool? = nil, directUrl: String? = nil,
    bearerToken: String? = nil
  ) {
    self.namespace = namespace
    self.service = service
    self.port = port
    self.prefix = prefix
    self.https = https
    self.directUrl = directUrl
    self.bearerToken = bearerToken
  }

  init?(json: JSONValue?) {
    guard let json, case .object = json else { return nil }
    namespace = json["namespace"]?.stringValue ?? ""
    service = json["service"]?.stringValue ?? ""
    port = json["port"]?.intValue ?? 0
    prefix = json["prefix"]?.stringValue ?? ""
    if case .bool(let value) = json["https"] { https = value }
    directUrl = json["directUrl"]?.stringValue
    bearerToken = json["bearerToken"]?.stringValue
  }

  var json: JSONValue {
    var members: [String: JSONValue] = [
      "namespace": .string(namespace), "service": .string(service), "port": .number(Double(port)),
      "prefix": .string(prefix),
    ]
    if let https { members["https"] = .bool(https) }
    if let directUrl { members["directUrl"] = .string(directUrl) }
    if let bearerToken { members["bearerToken"] = .string(bearerToken) }
    return .object(members)
  }
}

/// The resource types whose metrics a cluster can hide (`ClusterMetricsResourceType`).
public enum ClusterMetricsResourceType: String, CaseIterable, Sendable {
  case cluster = "Cluster"
  case node = "Node"
  case pod = "Pod"
  case deployment = "Deployment"
  case statefulSet = "StatefulSet"
  case container = "Container"
  case ingress = "Ingress"
  case volumeClaim = "PersistentVolumeClaim"
  case replicaSet = "ReplicaSet"
  case daemonSet = "DaemonSet"
  case job = "Job"
  case namespace = "Namespace"

  /// The name of the case in the TypeScript enum. "Hide all metrics" stores these names, not the
  /// values, as the Electron app does.
  public var enumKey: String {
    switch self {
    case .volumeClaim: "VolumeClaim"
    default: rawValue
    }
  }
}

public let initialNodeShellImage = "docker.io/library/alpine"
public let initialNodeShellWindowsImage = "mcr.microsoft.com/powershell"
public let initialDebugContainerImage = "docker.io/library/alpine"
public let initialFilesystemMountpoints = "/|/local"

/// The `preferences` of a cluster in the cluster store. It keeps every key it does not know, so
/// that a write does not drop what a newer version, or an extension, stored.
public struct ClusterPreferences: Equatable, Sendable {
  var members: [String: JSONValue]

  public init() {
    members = [:]
  }

  init(json: JSONValue?) {
    if case .object(let members)? = json { self.members = members } else { members = [:] }
  }

  var json: JSONValue { .object(members) }

  private func text(_ key: String) -> String? { members[key]?.stringValue }

  private mutating func set(_ key: String, text: String?) {
    members[key] = text.map(JSONValue.string)
  }

  public var clusterName: String? {
    get { text("clusterName") }
    set { set("clusterName", text: newValue) }
  }
  public var terminalCWD: String? {
    get { text("terminalCWD") }
    set { set("terminalCWD", text: newValue) }
  }
  public var defaultNamespace: String? {
    get { text("defaultNamespace") }
    set { set("defaultNamespace", text: newValue) }
  }
  public var httpsProxy: String? {
    get { text("httpsProxy") }
    set { set("httpsProxy", text: newValue) }
  }
  public var nodeShellImage: String? {
    get { text("nodeShellImage") }
    set { set("nodeShellImage", text: newValue) }
  }
  public var nodeShellWindowsImage: String? {
    get { text("nodeShellWindowsImage") }
    set { set("nodeShellWindowsImage", text: newValue) }
  }
  public var imagePullSecret: String? {
    get { text("imagePullSecret") }
    set { set("imagePullSecret", text: newValue) }
  }
  public var debugContainerImage: String? {
    get { text("debugContainerImage") }
    set { set("debugContainerImage", text: newValue) }
  }
  public var kubectlPath: String? {
    get { text("kubectlPath") }
    set { set("kubectlPath", text: newValue) }
  }
  public var helmPath: String? {
    get { text("helmPath") }
    set { set("helmPath", text: newValue) }
  }
  public var filesystemMountpoints: String? {
    get { text("filesystemMountpoints") }
    set { set("filesystemMountpoints", text: newValue) }
  }

  /// The icon: an image as a `data:` URL, a color, `null` when the user asked for the automatic
  /// color, or nothing.
  public var icon: StoredText {
    get { StoredText(members["icon"]) }
    set { members["icon"] = newValue.json }
  }
  public var iconShortName: StoredText {
    get { StoredText(members["iconShortName"]) }
    set { members["iconShortName"] = newValue.json }
  }

  public var skipNamespaceAuthorizationCheck: Bool? {
    get { if case .bool(let value)? = members["skipNamespaceAuthorizationCheck"] { value } else { nil } }
    set { members["skipNamespaceAuthorizationCheck"] = newValue.map(JSONValue.bool) }
  }

  public var hiddenMetrics: [String]? {
    get {
      guard case .array(let items)? = members["hiddenMetrics"] else { return nil }
      return items.compactMap(\.stringValue)
    }
    set { members["hiddenMetrics"] = newValue.map { .array($0.map(JSONValue.string)) } }
  }

  /// `GET` or `POST`; a stored value that is neither counts as `POST`.
  public var prometheusRequestMethod: String? {
    get { text("prometheusRequestMethod") }
    set { set("prometheusRequestMethod", text: newValue) }
  }

  public var prometheus: PrometheusAddress? {
    get { PrometheusAddress(json: members["prometheus"]) }
    set { members["prometheus"] = newValue?.json }
  }

  /// The type of the Prometheus provider, such as `helm` or `openshift`.
  public var prometheusProviderType: String? {
    get { members["prometheusProvider"]?["type"]?.stringValue }
    set { members["prometheusProvider"] = newValue.map { .object(["type": .string($0)]) } }
  }
}
