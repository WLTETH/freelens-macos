/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation
import KubeKit
import SidecarClient

/// An object of a custom resource: the common fields of every object and the whole object as it was
/// sent, which the printer columns of its definition read with a JSONPath.
///
/// The model has no resource of its own: every store of one makes it with the resource of its
/// definition, `ResourceKind(CustomResource.self, resource: …)`.
public struct CustomResource: KubeModel {
  /// Not used: a store of custom resources always has the resource of its definition.
  public static let resource = KubeResource(
    group: "", version: "v1", plural: "customresources", kind: "CustomResource", isNamespaced: true)

  public var kind: String?
  public var apiVersion: String?
  public var metadata: KubeMetadata
  /// The object as the API server sent it.
  public var raw: JSONValue

  private enum CodingKeys: String, CodingKey {
    case kind, apiVersion, metadata
  }

  public init(
    kind: String? = nil, apiVersion: String? = nil, metadata: KubeMetadata = KubeMetadata(),
    raw: JSONValue = .object([:])
  ) {
    self.kind = kind
    self.apiVersion = apiVersion
    self.metadata = metadata
    self.raw = raw
  }

  public init(from decoder: Decoder) throws {
    raw = try JSONValue(from: decoder)
    let values = try decoder.container(keyedBy: CodingKeys.self)
    kind = try values.decodeIfPresent(String.self, forKey: .kind)
    apiVersion = try values.decodeIfPresent(String.self, forKey: .apiVersion)
    metadata = try values.decodeIfPresent(KubeMetadata.self, forKey: .metadata) ?? KubeMetadata()
  }

  public func encode(to encoder: Encoder) throws {
    var object: [String: JSONValue] = [:]
    if case .object(let members) = raw { object = members }
    if let kind { object["kind"] = .string(kind) }
    if let apiVersion { object["apiVersion"] = .string(apiVersion) }
    try JSONValue.object(object).encode(to: encoder)
  }

  /// The value a printer column reads (`safeJSONPathValue`).
  public func value(at jsonPath: String) -> JSONValue? {
    JSONPathQuery.value(jsonPath, in: raw)
  }

  /// The text of a printer column in a list (`formatJSONValue`).
  public func text(at jsonPath: String) -> String {
    JSONText.format(value(at: jsonPath))
  }

  /// `status.conditions`, which the details show.
  public var conditions: [KubeCondition] {
    guard case .array(let items)? = raw["status"]?["conditions"] else { return [] }
    return items.compactMap { item in
      guard let data = try? item.serialized() else { return nil }
      return try? JSONDecoder().decode(KubeCondition.self, from: data)
    }
  }
}
