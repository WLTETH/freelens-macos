/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation

/// `PropagationPolicy` of `packages/kube-api`: how the dependents of a deleted object are handled.
public enum KubePropagationPolicy: String, Sendable, Codable {
  case orphan = "Orphan"
  case foreground = "Foreground"
  case background = "Background"
}

/// `DeleteOptions` of `packages/kube-api`. Encoded as the body of a delete, with the `kind` and
/// `apiVersion` the TypeScript adds.
public struct KubeDeleteOptions: Sendable, Equatable, Encodable {
  public struct Preconditions: Sendable, Equatable, Encodable {
    public var resourceVersion: String?
    public var uid: String?

    public init(resourceVersion: String? = nil, uid: String? = nil) {
      self.resourceVersion = resourceVersion
      self.uid = uid
    }
  }

  /// Zero deletes at once; `nil` uses the default of the kind.
  public var gracePeriodSeconds: Int?
  public var preconditions: Preconditions?
  public var orphanDependents: Bool?
  public var propagationPolicy: KubePropagationPolicy?
  public var dryRun: [String]?

  public init(
    gracePeriodSeconds: Int? = nil, preconditions: Preconditions? = nil, orphanDependents: Bool? = nil,
    propagationPolicy: KubePropagationPolicy? = nil, dryRun: [String]? = nil
  ) {
    self.gracePeriodSeconds = gracePeriodSeconds
    self.preconditions = preconditions
    self.orphanDependents = orphanDependents
    self.propagationPolicy = propagationPolicy
    self.dryRun = dryRun
  }

  private enum CodingKeys: String, CodingKey {
    case kind, apiVersion, gracePeriodSeconds, preconditions, orphanDependents, propagationPolicy, dryRun
  }

  public func encode(to encoder: Encoder) throws {
    var container = encoder.container(keyedBy: CodingKeys.self)
    try container.encode("DeleteOptions", forKey: .kind)
    try container.encode("v1", forKey: .apiVersion)
    try container.encodeIfPresent(gracePeriodSeconds, forKey: .gracePeriodSeconds)
    try container.encodeIfPresent(preconditions, forKey: .preconditions)
    try container.encodeIfPresent(orphanDependents, forKey: .orphanDependents)
    try container.encodeIfPresent(propagationPolicy, forKey: .propagationPolicy)
    try container.encodeIfPresent(dryRun, forKey: .dryRun)
  }
}

/// `Scale` of `packages/kube-object`, the `/scale` sub-resource.
public struct KubeScale: Sendable, Equatable, Decodable {
  public struct Spec: Sendable, Equatable, Decodable {
    public var replicas: Int?
  }

  public struct Status: Sendable, Equatable, Decodable {
    public var replicas: Int?
    public var selector: String?
  }

  public var apiVersion: String?
  public var kind: String?
  public var spec: Spec?
  public var status: Status?
}
