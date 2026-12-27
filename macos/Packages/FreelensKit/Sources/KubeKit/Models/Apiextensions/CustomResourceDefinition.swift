/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation
import SidecarClient

public struct AdditionalPrinterColumn: Codable, Sendable, Equatable {
  public var name: String
  public var type: String?
  public var priority: Int?
  public var format: String?
  public var description: String?
  public var jsonPath: String?

  public init(
    name: String, type: String? = nil, priority: Int? = nil, format: String? = nil, description: String? = nil,
    jsonPath: String? = nil
  ) {
    self.name = name
    self.type = type
    self.priority = priority
    self.format = format
    self.description = description
    self.jsonPath = jsonPath
  }

  private enum CodingKeys: String, CodingKey {
    case name, type, priority, format, description, jsonPath
    // `apiextensions.k8s.io/v1beta1` spells it `JSONPath`.
    case legacyJSONPath = "JSONPath"
  }

  public init(from decoder: Decoder) throws {
    let values = try decoder.container(keyedBy: CodingKeys.self)
    name = try values.decode(String.self, forKey: .name)
    type = try values.decodeIfPresent(String.self, forKey: .type)
    priority = try values.decodeIfPresent(Int.self, forKey: .priority)
    format = try values.decodeIfPresent(String.self, forKey: .format)
    description = try values.decodeIfPresent(String.self, forKey: .description)
    jsonPath =
      try values.decodeIfPresent(String.self, forKey: .jsonPath)
      ?? values.decodeIfPresent(String.self, forKey: .legacyJSONPath)
  }

  public func encode(to encoder: Encoder) throws {
    var values = encoder.container(keyedBy: CodingKeys.self)
    try values.encode(name, forKey: .name)
    try values.encodeIfPresent(type, forKey: .type)
    try values.encodeIfPresent(priority, forKey: .priority)
    try values.encodeIfPresent(format, forKey: .format)
    try values.encodeIfPresent(description, forKey: .description)
    try values.encodeIfPresent(jsonPath, forKey: .jsonPath)
  }
}

public struct CustomResourceDefinitionVersion: Codable, Sendable, Equatable {
  public struct Validation: Codable, Sendable, Equatable {
    /// The JSON schema of the resource, as sent.
    public var openAPIV3Schema: JSONValue?
  }

  public var name: String
  public var served: Bool?
  public var storage: Bool?
  public var schema: Validation?
  public var additionalPrinterColumns: [AdditionalPrinterColumn]?
}

public struct CustomResourceDefinitionNames: Codable, Sendable, Equatable {
  public var categories: [String]?
  public var kind: String
  public var listKind: String?
  public var plural: String
  public var shortNames: [String]?
  public var singular: String?
}

public struct CustomResourceDefinitionSpec: Codable, Sendable, Equatable {
  public var group: String
  /// Only in `apiextensions.k8s.io/v1beta1`.
  public var version: String?
  public var names: CustomResourceDefinitionNames
  /// `Namespaced` or `Cluster`.
  public var scope: String?
  /// Only in `v1beta1`.
  public var validation: CustomResourceDefinitionVersion.Validation?
  public var versions: [CustomResourceDefinitionVersion]?
  public var conversion: JSONValue?
  /// Only in `v1beta1`.
  public var additionalPrinterColumns: [AdditionalPrinterColumn]?
  public var preserveUnknownFields: Bool?
}

public struct CustomResourceDefinitionStatus: Codable, Sendable, Equatable {
  public var conditions: [KubeCondition]?
  public var acceptedNames: CustomResourceDefinitionNames?
  public var storedVersions: [String]?
}

/// `CustomResourceDefinition` of `packages/kube-object`.
public struct CustomResourceDefinition: KubeModel {
  public static let resource = KubeResource(
    group: "apiextensions.k8s.io", version: "v1", plural: "customresourcedefinitions",
    kind: "CustomResourceDefinition", isNamespaced: false)
  public static let versionOptions = KubeVersionOptions(checkPreferredVersion: true)

  public var kind: String?
  public var apiVersion: String?
  public var metadata: KubeMetadata
  public var spec: CustomResourceDefinitionSpec?
  public var status: CustomResourceDefinitionStatus?

  public var names: CustomResourceDefinitionNames? { spec?.names }
  public var pluralName: String { spec?.names.plural ?? "" }
  public var resourceKind: String { spec?.names.kind ?? "" }
  public var group: String { spec?.group ?? "" }
  public var scope: String? { spec?.scope }
  public var isNamespaced: Bool { spec?.scope == "Namespaced" }
  public var storedVersions: String { (status?.storedVersions ?? []).joined(separator: ", ") }

  /// `getResourceTitle()`: the plural name with a capital.
  public var resourceTitle: String { pluralName.prefix(1).uppercased() + pluralName.dropFirst() }

  /// `getServedVersions()`: the served versions, the most stable and newest first (`v2`,
  /// `v2beta1`, `v1`, `v1alpha1`), versions that do not follow the Kubernetes pattern after them.
  public var servedVersions: [CustomResourceDefinitionVersion] {
    (spec?.versions ?? []).filter { $0.served == true }.stableSorted { Self.hasPriority($0.name, over: $1.name) }
  }

  /// `getPreferredVersion()`: the storage version when it is served, else the first served one,
  /// else the storage version. For `v1beta1`, the single version of the spec. `nil` where the
  /// TypeScript throws: an unknown `apiVersion`, or no version at all.
  public var preferredVersion: CustomResourceDefinitionVersion? {
    switch apiVersion {
    case "apiextensions.k8s.io/v1":
      let storage = (spec?.versions ?? []).first { $0.storage == true }
      if let storage, storage.served == true { return storage }
      return servedVersions.first ?? storage
    case "apiextensions.k8s.io/v1beta1":
      guard let spec else { return nil }
      return CustomResourceDefinitionVersion(
        name: spec.version ?? "", served: true, storage: true, schema: spec.validation,
        additionalPrinterColumns: spec.additionalPrinterColumns)
    default:
      return nil
    }
  }

  /// `getVersion()`.
  public var version: String? { preferredVersion?.name }

  /// `getVersions()`: the names of all versions.
  public var versions: [String]? { spec?.versions?.map(\.name) }

  /// `getResourceApiBase()`: `/apis/<group>/<version>/<plural>`.
  public func resourceApiBase(version: String? = nil) -> String? {
    guard let version = version ?? self.version else { return nil }
    return "/apis/\(group)/\(version)/\(pluralName)"
  }

  /// `getResourceUrl()`: the route of the custom resources, `/crd/<group>/<plural>`. The segments
  /// are not encoded, as `buildURL` leaves them.
  public var resourceUrl: String { "/crd/\(group)/\(pluralName)" }

  /// Where the custom resources live, for a store of them.
  public func customResource(version: String? = nil) -> KubeResource? {
    guard let version = version ?? self.version else { return nil }
    return KubeResource(group: group, version: version, plural: pluralName, kind: resourceKind, isNamespaced: isNamespaced)
  }

  /// `getPrinterColumns()`: the columns of the preferred version, without `Age`, and with
  /// `ignorePriority` false without the ones that have a priority.
  public func printerColumns(ignorePriority: Bool = true) -> [AdditionalPrinterColumn] {
    (preferredVersion?.additionalPrinterColumns ?? []).filter {
      $0.name.lowercased() != "age" && (ignorePriority || ($0.priority ?? 0) == 0)
    }
  }

  public var conditions: [KubeCondition] { status?.conditions ?? [] }

  private struct VersionRank: Comparable {
    var stability: Int
    var major: Int
    var minor: Int

    static func < (lhs: VersionRank, rhs: VersionRank) -> Bool {
      (lhs.stability, lhs.major, lhs.minor) < (rhs.stability, rhs.major, rhs.minor)
    }
  }

  // `^v(\d+)(?:(alpha|beta)(\d+))?$`
  private static func rank(_ name: String) -> VersionRank? {
    guard let match = name.wholeMatch(of: /v(\d+)(?:(alpha|beta)(\d+))?/) else { return nil }
    let stability = match.2.map { $0 == "alpha" ? 0 : 1 } ?? 2
    return VersionRank(stability: stability, major: Int(match.1) ?? 0, minor: match.3.flatMap { Int($0) } ?? 0)
  }

  /// `compareByKubeVersionPriority(left, right) < 0`.
  static func hasPriority(_ left: String, over right: String) -> Bool {
    switch (rank(left), rank(right)) {
    case let (left?, right?): return right < left
    case (_?, nil): return true
    case (nil, _?): return false
    case (nil, nil): return left < right
    }
  }
}
