/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation
import KubeKit

/// The facts of the information strip of the cluster overview, from the nodes of the cluster.
/// A port of `cluster-info-summary.ts`.
public enum ClusterInfoSummary {
  /// How many minor versions a kubelet may be behind the API server.
  public static let supportedKubeletMinorLag = 3

  public struct ValueCount: Equatable, Sendable {
    public var value: String
    public var count: Int
  }

  public struct KubeletSkew: Equatable, Sendable {
    /// Kubelet versions of a later minor than the API server.
    public var newerThanApiServer: [String] = []
    /// Kubelet versions more than `supportedKubeletMinorLag` minors behind the API server.
    public var olderThanSupported: [String] = []

    public var hasSkew: Bool { !newerThanApiServer.isEmpty || !olderThanSupported.isEmpty }
  }

  public struct NodeSummary: Equatable, Sendable {
    public var total = 0
    public var ready = 0
    public var controlPlane = 0
    /// Control plane nodes that take workloads too, as the single node of kind, minikube or k3s.
    public var schedulableControlPlane = 0
    public var workers = 0
    public var kubeletVersions: [ValueCount] = []
    public var osImages: [ValueCount] = []
    public var platforms: [ValueCount] = []
    public var containerRuntimes: [ValueCount] = []
    public var skew = KubeletSkew()
  }

  struct MinorVersion: Equatable {
    var major: Int
    var minor: Int
  }

  /// `parseMinorVersion`: `v1.31.2` is 1.31. `nil` when the text does not start with a version.
  static func parseMinorVersion(_ version: String) -> MinorVersion? {
    let text = version.trimmingCharacters(in: .whitespacesAndNewlines)
    guard let match = text.wholeMatch(of: /^v?(\d+)\.(\d+).*/.dotMatchesNewlines()) else { return nil }
    guard let major = Int(match.1), let minor = Int(match.2) else { return nil }
    return MinorVersion(major: major, minor: minor)
  }

  /// `minorsBehind`: the minors that `version` is behind `reference`. A version of another major
  /// is infinitely far away.
  private static func minorsBehind(_ version: MinorVersion, _ reference: MinorVersion) -> Double {
    if version.major == reference.major { return Double(reference.minor - version.minor) }
    return Double(reference.major - version.major) * .infinity
  }

  public static func kubeletSkew(kubeletVersions: [String], apiServerVersion: String) -> KubeletSkew {
    var skew = KubeletSkew()
    guard let apiServer = parseMinorVersion(apiServerVersion) else { return skew }
    for version in kubeletVersions {
      guard let kubelet = parseMinorVersion(version) else { continue }
      let behind = minorsBehind(kubelet, apiServer)
      if behind < 0 {
        skew.newerThanApiServer.append(version)
      } else if behind > Double(supportedKubeletMinorLag) {
        skew.olderThanSupported.append(version)
      }
    }
    return skew
  }

  /// `countDistinct`: the trimmed values that are not empty, most frequent first, then by value
  /// with numbers compared as numbers.
  public static func countDistinct(_ values: [String?]) -> [ValueCount] {
    var counts: [String: Int] = [:]
    var order: [String] = []
    for value in values {
      guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else { continue }
      if counts[trimmed] == nil { order.append(trimmed) }
      counts[trimmed, default: 0] += 1
    }
    let english = Locale(identifier: "en")
    return order.map { ValueCount(value: $0, count: counts[$0] ?? 0) }.sorted { left, right in
      if left.count != right.count { return left.count > right.count }
      return left.value.compare(right.value, options: .numeric, range: nil, locale: english) == .orderedAscending
    }
  }

  private static func isReady(_ node: Node) -> Bool {
    node.status?.conditions?.contains { $0.type == "Ready" && $0.status == "True" } ?? false
  }

  private static let controlPlaneTaintKeys: Set<String> = [
    "node-role.kubernetes.io/control-plane", "node-role.kubernetes.io/master",
  ]

  private static func takesWorkloads(_ node: Node) -> Bool {
    !node.isUnschedulable
      && !node.taints.contains {
        controlPlaneTaintKeys.contains($0.key) && ($0.effect == "NoSchedule" || $0.effect == "NoExecute")
      }
  }

  private static func platform(of node: Node) -> String? {
    guard let system = node.status?.nodeInfo?.operatingSystem, !system.isEmpty,
      let architecture = node.status?.nodeInfo?.architecture, !architecture.isEmpty
    else { return nil }
    return "\(system)/\(architecture)"
  }

  public static func summarize(nodes: [Node], apiServerVersion: String) -> NodeSummary {
    let controlPlaneNodes = nodes.filter(\.isMasterNode)
    let kubeletVersions = countDistinct(nodes.map { $0.status?.nodeInfo?.kubeletVersion })
    var summary = NodeSummary()
    summary.total = nodes.count
    summary.ready = nodes.filter(isReady).count
    summary.controlPlane = controlPlaneNodes.count
    summary.schedulableControlPlane = controlPlaneNodes.filter(takesWorkloads).count
    summary.workers = nodes.count - controlPlaneNodes.count
    summary.kubeletVersions = kubeletVersions
    summary.osImages = countDistinct(nodes.map { $0.status?.nodeInfo?.osImage })
    summary.platforms = countDistinct(nodes.map(platform(of:)))
    summary.containerRuntimes = countDistinct(nodes.map { $0.status?.nodeInfo?.containerRuntimeVersion })
    summary.skew = kubeletSkew(kubeletVersions: kubeletVersions.map(\.value), apiServerVersion: apiServerVersion)
    return summary
  }

  public static func describe(_ skew: KubeletSkew, apiServerVersion: String) -> [String] {
    skew.newerThanApiServer.map {
      "Kubelet \($0) is newer than the API server (\(apiServerVersion)), which is not supported."
    }
      + skew.olderThanSupported.map {
        "Kubelet \($0) is more than \(supportedKubeletMinorLag) minor versions older than the API server (\(apiServerVersion)), which is not supported."
      }
  }

  /// `describeRoles`: such as `1 control plane (schedulable), 2 workers`. `nil` without nodes.
  public static func describeRoles(_ summary: NodeSummary) -> String? {
    let schedulable =
      summary.schedulableControlPlane == 0
      ? ""
      : summary.schedulableControlPlane == summary.controlPlane
        ? " (schedulable)" : " (\(summary.schedulableControlPlane) schedulable)"

    var roles: [String] = []
    if summary.controlPlane > 0 { roles.append("\(summary.controlPlane) control plane\(schedulable)") }
    if summary.workers > 0 { roles.append("\(summary.workers) \(summary.workers == 1 ? "worker" : "workers")") }
    return roles.isEmpty ? nil : roles.joined(separator: ", ")
  }

  /// `formatDistinct` of the information strip: one value alone, else each value with its count.
  public static func formatDistinct(_ values: [ValueCount]) -> String {
    if values.isEmpty { return "unknown" }
    if values.count == 1 { return values[0].value }
    return values.map { "\($0.value) (\($0.count))" }.joined(separator: ", ")
  }
}
