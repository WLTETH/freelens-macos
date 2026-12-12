/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation
import SidecarClient

/// `PodStatusPhase`: what `Pod.getStatus()` answers.
public enum PodStatusPhase: String, Sendable, Equatable {
  case terminated = "Terminated"
  case failed = "Failed"
  case pending = "Pending"
  case running = "Running"
  case succeeded = "Succeeded"
  case evicted = "Evicted"
}

public struct ContainerState: Codable, Sendable, Equatable {
  public struct Running: Codable, Sendable, Equatable { public var startedAt: String? }
  public struct Waiting: Codable, Sendable, Equatable {
    public var reason: String?
    public var message: String?
  }
  public struct Terminated: Codable, Sendable, Equatable {
    public var startedAt: String?
    public var finishedAt: String?
    public var exitCode: Int?
    public var reason: String?
    public var containerID: String?
    public var message: String?
    public var signal: Int?
  }

  public var running: Running?
  public var waiting: Waiting?
  public var terminated: Terminated?
}

public struct PodContainerStatus: Codable, Sendable, Equatable {
  public var name: String
  public var state: ContainerState?
  public var lastState: ContainerState?
  public var ready: Bool?
  public var restartCount: Int?
  public var image: String?
  public var imageID: String?
  public var containerID: String?
  public var started: Bool?
}

/// A volume of a pod. A volume has its name and one source, which is named by its key
/// (`secret`, `emptyDir`, ...); the source is kept as sent.
public struct PodVolume: Codable, Sendable, Equatable {
  public var name: String
  /// The key of the source, such as `persistentVolumeClaim`.
  public var kind: String?
  public var source: JSONValue?

  private struct AnyKey: CodingKey {
    var stringValue: String
    var intValue: Int? { nil }
    init?(stringValue: String) { self.stringValue = stringValue }
    init?(intValue: Int) { nil }
  }

  public init(from decoder: Decoder) throws {
    let members = try decoder.singleValueContainer().decode([String: JSONValue].self)
    name = members["name"]?.stringValue ?? ""
    // A volume has one source; the first key in order, so that the answer does not change between runs.
    let sourceKey = members.keys.filter { $0 != "name" }.sorted().first
    kind = sourceKey
    source = sourceKey.flatMap { members[$0] }
  }

  public func encode(to encoder: Encoder) throws {
    var members: [String: JSONValue] = ["name": .string(name)]
    if let kind, let source { members[kind] = source }
    var container = encoder.singleValueContainer()
    try container.encode(members)
  }

  public var secretName: String? { kind == "secret" ? source?["secretName"]?.stringValue : nil }
  public var claimName: String? { kind == "persistentVolumeClaim" ? source?["claimName"]?.stringValue : nil }
}

public struct PodReadinessGate: Codable, Sendable, Equatable {
  public var conditionType: String
}

public struct HostAlias: Codable, Sendable, Equatable {
  public var ip: String
  public var hostnames: [String]?
}

public struct PodSpec: Codable, Sendable, Equatable {
  public var containers: [Container]?
  public var initContainers: [Container]?
  public var ephemeralContainers: [Container]?
  public var volumes: [PodVolume]?
  public var nodeName: String?
  public var nodeSelector: [String: String]?
  public var tolerations: [Toleration]?
  /// `nodeAffinity`, `podAffinity` and `podAntiAffinity`, as sent.
  public var affinity: JSONValue?
  public var securityContext: JSONValue?
  public var readinessGates: [PodReadinessGate]?
  public var imagePullSecrets: [LocalObjectReference]?
  public var hostAliases: [HostAlias]?
  public var activeDeadlineSeconds: Int?
  public var automountServiceAccountToken: Bool?
  public var dnsPolicy: String?
  public var enableServiceLinks: Bool?
  public var hostIPC: Bool?
  public var hostNetwork: Bool?
  public var hostPID: Bool?
  public var hostname: String?
  public var os: JSONValue?
  public var overhead: [String: String]?
  public var preemptionPolicy: String?
  public var priority: Int?
  public var priorityClassName: String?
  public var restartPolicy: String?
  public var runtimeClassName: String?
  public var schedulerName: String?
  public var serviceAccount: String?
  public var serviceAccountName: String?
  public var setHostnameAsFQDN: Bool?
  public var shareProcessNamespace: Bool?
  public var subdomain: String?
  public var terminationGracePeriodSeconds: Int?
  public var topologySpreadConstraints: [JSONValue]?
  public var resources: ResourceRequirements?
}

public struct PodIP: Codable, Sendable, Equatable { public var ip: String }

public struct PodStatus: Codable, Sendable, Equatable {
  public var phase: String?
  public var conditions: [KubeCondition]?
  public var message: String?
  public var reason: String?
  public var nominatedNodeName: String?
  public var hostIP: String?
  public var hostIPs: [PodIP]?
  public var podIP: String?
  public var podIPs: [PodIP]?
  public var startTime: String?
  public var initContainerStatuses: [PodContainerStatus]?
  public var containerStatuses: [PodContainerStatus]?
  public var ephemeralContainerStatuses: [PodContainerStatus]?
  public var qosClass: String?
}

/// `Pod` of `packages/kube-object`.
public struct Pod: KubeModel {
  public static let resource = KubeResource(group: "", version: "v1", plural: "pods", kind: "Pod", isNamespaced: true)

  public var kind: String?
  public var apiVersion: String?
  public var metadata: KubeMetadata
  public var spec: PodSpec?
  public var status: PodStatus?

  public var initContainers: [Container] { spec?.initContainers ?? [] }
  public var ephemeralContainers: [Container] { spec?.ephemeralContainers ?? [] }
  public var containers: [Container] { spec?.containers ?? [] }

  /// `getAllContainers()`: containers, init containers, then ephemeral ones.
  public var allContainers: [Container] { containers + initContainers + ephemeralContainers }

  /// `getAllContainersWithType()`.
  public var allContainersWithType: [ContainerWithType] {
    containers.map { ContainerWithType(container: $0, type: .containers) }
      + initContainers.map { ContainerWithType(container: $0, type: .initContainers) }
      + ephemeralContainers.map { ContainerWithType(container: $0, type: .ephemeralContainers) }
  }

  /// `getContainerStatuses()`: containers, then init containers, then ephemeral ones.
  public func containerStatuses(includeInit: Bool = true, includeEphemeral: Bool = true) -> [PodContainerStatus] {
    (status?.containerStatuses ?? [])
      + (includeInit ? status?.initContainerStatuses ?? [] : [])
      + (includeEphemeral ? status?.ephemeralContainerStatuses ?? [] : [])
  }

  /// `getRunningContainers()`: containers whose state is running, but not an ephemeral container
  /// that ran before.
  public var runningContainers: [Container] {
    let ephemeralNames = Set(ephemeralContainers.map(\.name))
    let running = Set(
      containerStatuses().filter {
        $0.state?.running != nil && !(ephemeralNames.contains($0.name) && $0.lastState?.terminated != nil)
      }.map(\.name))
    return allContainers.filter { running.contains($0.name) }
  }

  /// `getRestartsCount()`: of the containers, not the init containers.
  public var restartsCount: Int { (status?.containerStatuses ?? []).reduce(0) { $0 + ($1.restartCount ?? 0) } }

  public var qosClass: String { status?.qosClass ?? "" }
  public var reason: String { status?.reason ?? "" }
  public var priorityClassName: String { spec?.priorityClassName ?? "" }
  public var runtimeClassName: String { spec?.runtimeClassName ?? "" }
  public var serviceAccountName: String { spec?.serviceAccountName ?? "" }
  public var statusPhase: String? { status?.phase }
  public var conditions: [KubeCondition] { status?.conditions ?? [] }
  public var volumes: [PodVolume] { spec?.volumes ?? [] }
  public var tolerations: [Toleration] { spec?.tolerations ?? [] }
  public var nodeName: String? { spec?.nodeName }

  /// `getAffinityNumber()`: the number of kinds of affinity the spec sets.
  public var affinityNumber: Int {
    if case .object(let members)? = spec?.affinity { return members.count }
    return 0
  }

  /// `getSecrets()`.
  public var secrets: [String] { volumes.compactMap(\.secretName) }

  /// `getNodeSelectors()`: `key: value`.
  public var nodeSelectors: [String] {
    JSKeyOrder.entries(spec?.nodeSelector ?? [:]).map { "\($0.key): \($0.value)" }
  }

  /// `getSelectedNodeOs()`.
  public var selectedNodeOs: String? {
    let selector = spec?.nodeSelector
    return [selector?["kubernetes.io/os"], selector?["beta.kubernetes.io/os"]].compactMap { $0 }.first { !$0.isEmpty }
  }

  public var ips: [String] { (status?.podIPs ?? []).map(\.ip) }
  public var hostIPs: [String] { (status?.hostIPs ?? []).map(\.ip) }

  /// `getStatus()`.
  public var phase: PodStatusPhase {
    if reason == PodStatusPhase.evicted.rawValue { return .evicted }
    if statusPhase == PodStatusPhase.failed.rawValue { return .failed }
    if statusPhase == PodStatusPhase.succeeded.rawValue { return .succeeded }
    if statusPhase == PodStatusPhase.running.rawValue, conditions.contains(where: { $0.type == "Ready" && $0.status == "True" })
    {
      return .running
    }
    return .pending
  }

  /// `getStatusMessage()`: the phase, or what a pod that is being deleted is doing.
  public var statusMessage: String {
    if reason == PodStatusPhase.evicted.rawValue { return "Evicted" }
    if metadata.deletionTimestamp != nil {
      if containerStatuses().contains(where: { $0.state?.running != nil || $0.state?.waiting != nil }) {
        return "Terminating"
      } else if !finalizers.isEmpty {
        return "Finalizing"
      }
    }
    return statusPhase ?? "Waiting"
  }

  /// `hasIssues()`.
  public var hasIssues: Bool {
    guard let phase = statusPhase, !phase.isEmpty else { return true }
    if phase == "Succeeded" { return false }
    if phase == "Failed" || phase == "Pending" || phase == "Unknown" { return true }
    if containerStatuses().contains(where: { $0.state?.waiting?.reason == "CrashLoopBackOff" }) { return true }

    if !conditions.contains(where: { $0.type == "Ready" && $0.status == "True" }) {
      if hasUnreadyContainers || hasGateReadinessIssues { return true }
    }
    return false
  }

  private var hasUnreadyContainers: Bool {
    var statuses: [String: PodContainerStatus] = [:]
    for status in (self.status?.initContainerStatuses ?? []) + (self.status?.containerStatuses ?? []) {
      statuses[status.name] = status
    }
    for container in initContainers where container.restartPolicy == "Always" {
      if Self.isUnready(statuses[container.name]) { return true }
    }
    return containers.contains { Self.isUnready(statuses[$0.name]) }
  }

  private static func isUnready(_ status: PodContainerStatus?) -> Bool {
    guard let status else { return true }
    if status.ready == true { return false }
    return status.state?.terminated?.exitCode != 0
  }

  // Kubelet's Ready condition fails when a readiness gate is missing or not True.
  private var hasGateReadinessIssues: Bool {
    guard let gates = spec?.readinessGates, !gates.isEmpty else { return false }
    let byType = Dictionary(conditions.map { ($0.type, $0.status) }, uniquingKeysWith: { _, last in last })
    return gates.contains { byType[$0.conditionType] != "True" }
  }

  /// `getLivenessProbe()`, `getReadinessProbe()`, `getStartupProbe()`.
  public func livenessProbe(_ container: Container) -> [String] { Self.probeItems(container, container.livenessProbe) }
  public func readinessProbe(_ container: Container) -> [String] { Self.probeItems(container, container.readinessProbe) }
  public func startupProbe(_ container: Container) -> [String] { Self.probeItems(container, container.startupProbe) }

  private static func probeItems(_ container: Container, _ probe: Probe?) -> [String] {
    guard let probe else { return [] }
    var items: [String] = []

    if let httpGet = probe.httpGet {
      let scheme = (httpGet.scheme ?? "HTTP").lowercased()
      var port = httpGet.port.map(\.description) ?? ""
      // A named port is replaced with its number when the container declares it.
      if case .string(let name)? = httpGet.port,
        let number = container.ports?.first(where: { $0.name == name })?.containerPort, number != 0
      {
        port = String(number)
      }
      items += ["http-get", "\(scheme)://\(httpGet.host ?? ""):\(port)\(httpGet.path ?? "")"]
    }
    if let command = probe.exec?.command { items.append("exec [\(command.joined(separator: " "))]") }
    if let port = probe.tcpSocket?.port { items.append("tcp-socket :\(port)") }

    items += [
      "delay=\(probe.initialDelaySeconds ?? 0)s", "timeout=\(probe.timeoutSeconds ?? 0)s",
      "period=\(probe.periodSeconds ?? 0)s", "#success=\(probe.successThreshold ?? 0)",
      "#failure=\(probe.failureThreshold ?? 0)",
    ]
    return items
  }
}
