/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation

public struct NamespaceSpec: Codable, Sendable, Equatable {
  public var finalizers: [String]?
}

public struct NamespaceStatus: Codable, Sendable, Equatable {
  public var phase: String?
  public var conditions: [KubeCondition]?
}

/// `Namespace` of `packages/kube-object`.
public struct Namespace: KubeModel {
  public static let resource = KubeResource(
    group: "", version: "v1", plural: "namespaces", kind: "Namespace", isNamespaced: false)

  public var kind: String?
  public var apiVersion: String?
  public var metadata: KubeMetadata
  public var spec: NamespaceSpec?
  public var status: NamespaceStatus?

  /// `getStatus()`.
  public var phase: String {
    if metadata.deletionTimestamp != nil, !finalizers.isEmpty { return "Finalizing" }
    return status?.phase ?? "-"
  }

  /// `isSubnamespace()`: the hierarchical namespace controller names the parent in an annotation.
  public var isSubnamespace: Bool { annotationStrings().contains { $0.contains("hnc.x-k8s.io/subnamespace-of") } }

  /// `isChildOf()`.
  public func isChild(of parentName: String) -> Bool {
    labelStrings.contains("\(parentName).tree.hnc.x-k8s.io/depth=1")
  }

  public var isControlledByHNC: Bool { labelStrings.contains("hnc.x-k8s.io/included-namespace=true") }
}
