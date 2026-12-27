/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation
import SidecarClient

/// `metadata` of an object, as `KubeJsonApiObjectMetadata` of `packages/kube-object`. Fields the
/// views do not show (`clusterName`) are not decoded.
public struct KubeMetadata: Codable, Sendable, Equatable {
  public var name: String
  public var namespace: String?
  public var uid: String?
  public var resourceVersion: String?
  public var selfLink: String?
  public var generateName: String?
  public var generation: Int?
  public var creationTimestamp: String?
  public var deletionTimestamp: String?
  public var labels: [String: String]?
  public var annotations: [String: String]?
  public var finalizers: [String]?
  public var ownerReferences: [KubeOwnerReference]?
  /// The entries of `managedFields` as the API server sent them; `managedFieldsEntries` reads them.
  public var managedFields: [JSONValue]?

  public init(
    name: String = "", namespace: String? = nil, uid: String? = nil, resourceVersion: String? = nil,
    selfLink: String? = nil, creationTimestamp: String? = nil, deletionTimestamp: String? = nil,
    labels: [String: String]? = nil, annotations: [String: String]? = nil, finalizers: [String]? = nil,
    ownerReferences: [KubeOwnerReference]? = nil
  ) {
    self.name = name
    self.namespace = namespace
    self.uid = uid
    self.resourceVersion = resourceVersion
    self.selfLink = selfLink
    self.creationTimestamp = creationTimestamp
    self.deletionTimestamp = deletionTimestamp
    self.labels = labels
    self.annotations = annotations
    self.finalizers = finalizers
    self.ownerReferences = ownerReferences
  }

  private enum CodingKeys: String, CodingKey {
    case name, namespace, uid, resourceVersion, selfLink, generateName, generation, creationTimestamp
    case deletionTimestamp, labels, annotations, finalizers, ownerReferences, managedFields
  }

  public init(from decoder: Decoder) throws {
    let values = try decoder.container(keyedBy: CodingKeys.self)
    // An object without a name still decodes: one odd object must not fail a whole list.
    name = try values.decodeIfPresent(String.self, forKey: .name) ?? ""
    namespace = try values.decodeIfPresent(String.self, forKey: .namespace)
    uid = try values.decodeIfPresent(String.self, forKey: .uid)
    resourceVersion = try values.decodeIfPresent(String.self, forKey: .resourceVersion)
    selfLink = try values.decodeIfPresent(String.self, forKey: .selfLink)
    generateName = try values.decodeIfPresent(String.self, forKey: .generateName)
    generation = try values.decodeIfPresent(Int.self, forKey: .generation)
    creationTimestamp = try values.decodeIfPresent(String.self, forKey: .creationTimestamp)
    deletionTimestamp = try values.decodeIfPresent(String.self, forKey: .deletionTimestamp)
    labels = try values.decodeIfPresent([String: String].self, forKey: .labels)
    annotations = try values.decodeIfPresent([String: String].self, forKey: .annotations)
    finalizers = try values.decodeIfPresent([String].self, forKey: .finalizers)
    ownerReferences = try values.decodeIfPresent([KubeOwnerReference].self, forKey: .ownerReferences)
    // Shown only in the details; a `managedFields` of another shape must not fail the object.
    managedFields = try? values.decodeIfPresent([JSONValue].self, forKey: .managedFields)
  }

  /// The entries of `managedFields` that name a manager and an operation (`isManagedFieldsEntry` of
  /// `KubeObjectMeta`), in their order.
  public var managedFieldsEntries: [KubeManagedFieldsEntry] {
    (managedFields ?? []).compactMap(KubeManagedFieldsEntry.init)
  }
}

/// An entry of `metadata.managedFields`: who changed which fields of the object, and how.
public struct KubeManagedFieldsEntry: Sendable, Equatable {
  public var manager: String
  public var operation: String
  public var apiVersion: String?
  public var subresource: String?
  public var time: String?
  /// The fields, or `nil` when the entry has none.
  public var fieldsV1: JSONValue?

  /// The entry, or `nil` when `manager` or `operation` is not a non-empty string.
  public init?(_ value: JSONValue) {
    guard let manager = value["manager"]?.stringValue, !manager.isEmpty,
      let operation = value["operation"]?.stringValue, !operation.isEmpty
    else { return nil }
    self.manager = manager
    self.operation = operation
    apiVersion = value["apiVersion"]?.stringValue
    subresource = value["subresource"]?.stringValue
    time = value["time"]?.stringValue
    fieldsV1 = value["fieldsV1"]
  }
}

/// How the TypeScript `KubeApi` of a kind finds the API version to use, as its constructor options
/// declare them. Only declared here: the client resolves the version, against the discovery of the
/// cluster, later.
public struct KubeVersionOptions: Sendable, Equatable {
  /// `checkPreferredVersion`: ask the cluster which version of the group it prefers.
  public var checkPreferredVersion: Bool
  /// `fallbackApiBases`: list paths to try when the resource is not found, in order.
  public var fallbackApiBases: [String]
  /// `allowedUsableVersions`: per group, the versions that may be used, most preferred first.
  public var allowedUsableVersions: [String: [String]]

  public init(
    checkPreferredVersion: Bool = false, fallbackApiBases: [String] = [], allowedUsableVersions: [String: [String]] = [:]
  ) {
    self.checkPreferredVersion = checkPreferredVersion
    self.fallbackApiBases = fallbackApiBases
    self.allowedUsableVersions = allowedUsableVersions
  }

  /// The kind uses the version of its `resource`.
  public static let fixed = KubeVersionOptions()
}

/// A resource model: the fields every object of the API has, and where its kind lives. A model
/// is a struct with `kind`, `apiVersion`, `metadata`, and the `spec` and `status` or the
/// top-level fields of its kind. Every field is optional, as a decoder must not fail on what
/// the API server leaves out.
public protocol KubeModel: KubeObject, Equatable {
  static var resource: KubeResource { get }
  /// How the version of the API is found; `fixed` unless the TypeScript `KubeApi` of the kind checks.
  static var versionOptions: KubeVersionOptions { get }
  var kind: String? { get set }
  var apiVersion: String? { get set }
  var metadata: KubeMetadata { get set }
}

extension KubeModel {
  public static var versionOptions: KubeVersionOptions { .fixed }

  public var uid: String? { metadata.uid }
  public var name: String { metadata.name }
  public var namespace: String? { metadata.namespace.flatMap { $0.isEmpty ? nil : $0 } }
  public var resourceVersion: String? { metadata.resourceVersion }
  public var selfLink: String? { metadata.selfLink }
  public var labels: [String: String] { metadata.labels ?? [:] }
  public var ownerReferences: [KubeOwnerReference] { metadata.ownerReferences ?? [] }

  /// As `KubeApi.parseResponse`: `kind` and `apiVersion` set when given, and the self link set
  /// when the object has none or an empty one. An object keeps a `kind` it already has when
  /// none is given.
  public func completing(kind: String?, apiVersion: String?, selfLink: String) -> Self {
    var copy = self
    if let kind { copy.kind = kind }
    if let apiVersion { copy.apiVersion = apiVersion }
    if copy.metadata.selfLink?.isEmpty ?? true { copy.metadata.selfLink = selfLink }
    return copy
  }

  /// `getScopedName()`: namespace and name, without an empty part.
  public var scopedName: String { [namespace, name].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: "/") }

  /// `getCreationTimestamp()`: `nil` where the TypeScript answers with the current time.
  public var creationDate: Date? { metadata.creationTimestamp.flatMap(KubeTime.parse) }

  /// `getFinalizers()`.
  public var finalizers: [String] { metadata.finalizers ?? [] }

  /// `getLabels()`: `key=value` in the order of the keys.
  public var labelStrings: [String] { KubeLabels.stringify(metadata.labels) }

  /// `getAnnotations(filter)`: `key=value`, without the annotation of `kubectl apply` when filtering.
  public func annotationStrings(filter: Bool = false) -> [String] {
    let strings = KubeLabels.stringify(metadata.annotations)
    return filter ? strings.filter(KubeLabels.isNotResourceApplierAnnotation) : strings
  }

  /// `getSearchFields()`.
  public var searchFields: [String] { [name, namespace, id].compactMap { $0 } + labelStrings }

  /// `isKubeObjectNonSystem`.
  public var isNonSystem: Bool { !name.hasPrefix("system:") }
}

/// `stringifyLabels` and `filterOutResourceApplierAnnotations` of `packages/kube-object`.
public enum KubeLabels {
  /// `key=value` in the order of `Object.entries` (see `JSKeyOrder`).
  public static func stringify(_ labels: [String: String]?) -> [String] {
    JSKeyOrder.entries(labels ?? [:]).map { "\($0.key)=\($0.value)" }
  }

  public static func isNotResourceApplierAnnotation(_ label: String) -> Bool {
    !label.hasPrefix("kubectl.kubernetes.io/last-applied-configuration")
  }
}

enum KubeTime {
  static func parse(_ value: String) -> Date? {
    let plain = ISO8601DateFormatter()
    if let date = plain.date(from: value) { return date }
    let fractional = ISO8601DateFormatter()
    fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    return fractional.date(from: value)
  }
}
