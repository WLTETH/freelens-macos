/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation

/// `StorageClass` of `packages/kube-object`.
public struct StorageClass: KubeModel {
  public struct TopologySelectorTerm: Codable, Sendable, Equatable {
    public struct Requirement: Codable, Sendable, Equatable {
      public var key: String
      public var values: [String]?
    }

    public var matchLabelExpressions: [Requirement]?
  }

  public static let resource = KubeResource(
    group: "storage.k8s.io", version: "v1", plural: "storageclasses", kind: "StorageClass", isNamespaced: false)

  public var kind: String?
  public var apiVersion: String?
  public var metadata: KubeMetadata
  public var allowVolumeExpansion: Bool?
  public var allowedTopologies: [TopologySelectorTerm]?
  public var mountOptions: [String]?
  public var parameters: [String: String]?
  public var provisioner: String?
  public var volumeBindingMode: String?
  // Read through `reclaimPolicy`, which defaults as the TypeScript constructor does.
  private var reclaimPolicyValue: String?

  private enum CodingKeys: String, CodingKey {
    case kind, apiVersion, metadata, allowVolumeExpansion, allowedTopologies, mountOptions, parameters, provisioner
    case volumeBindingMode
    case reclaimPolicyValue = "reclaimPolicy"
  }

  /// The reclaim policy; `Delete` when the object names none, as the API server defaults it.
  public var reclaimPolicy: String { reclaimPolicyValue.flatMap { $0.isEmpty ? nil : $0 } ?? "Delete" }

  /// `getVolumeBindingMode()`.
  public var bindingMode: String { volumeBindingMode.flatMap { $0.isEmpty ? nil : $0 } ?? "-" }

  /// `isDefault()`: the annotation of the current or of the beta API.
  public var isDefault: Bool {
    let annotations = metadata.annotations ?? [:]
    return annotations["storageclass.kubernetes.io/is-default-class"] == "true"
      || annotations["storageclass.beta.kubernetes.io/is-default-class"] == "true"
  }
}
