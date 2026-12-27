/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation
import SidecarClient

/// Helm failed, or main said so. The text is what Helm printed.
public struct HelmError: Error, LocalizedError, Equatable, Sendable {
  public var message: String
  public init(_ message: String) { self.message = message }
  public var errorDescription: String? { message }
}

/// The names of the channels of the sidecar that the Helm pages use. `list-helm-releases` and
/// `get-helm-release` are request channels of main; the others belong to the native bridge
/// (`packages/core/src/main/native-bridge/helm/`).
public enum HelmChannels {
  public static let listReleases = "list-helm-releases"
  public static let getRelease = "get-helm-release"
  public static let charts = "helm:charts"
  public static let chartVersions = "helm:chart-versions"
  public static let chartReadme = "helm:chart-readme"
  public static let chartValues = "helm:chart-values"
  public static let releaseHistory = "helm:release-history"
  public static let releaseValues = "helm:release-values"
  public static let install = "helm:install"
  public static let update = "helm:update"
  public static let rollback = "helm:rollback"
  public static let delete = "helm:delete"
  /// Main sends it when the active repositories change (`helmRepositoriesChangedChannel`).
  public static let repositoriesChanged = "helm-repositories-changed"
}

/// What the Helm pages ask of Helm. `HelmSidecarAPI` asks the sidecar; tests put a fake in its place.
public protocol HelmAPI: Sendable {
  func charts() async throws -> [HelmChart]
  func versions(repo: String, chart: String) async throws -> [HelmChart]
  func readme(repo: String, chart: String, version: String?) async throws -> String
  func values(repo: String, chart: String, version: String?) async throws -> String

  /// The releases of a namespace, or of every namespace when `namespace` is `nil`.
  func releases(clusterId: String, namespace: String?) async throws -> [HelmRelease]
  func release(clusterId: String, name: String, namespace: String) async throws -> HelmReleaseDetails
  func history(clusterId: String, name: String, namespace: String) async throws -> [HelmReleaseRevision]
  func releaseValues(clusterId: String, name: String, namespace: String, all: Bool) async throws -> String

  func install(clusterId: String, request: HelmInstallRequest) async throws -> HelmReleaseUpdate
  func update(clusterId: String, request: HelmUpdateRequest) async throws -> HelmReleaseUpdate
  func rollback(clusterId: String, name: String, namespace: String, revision: Int) async throws
  func delete(clusterId: String, name: String, namespace: String) async throws
}

/// `helm install`: the chart as `<repository>/<chart>`, and the values as YAML text.
public struct HelmInstallRequest: Equatable, Sendable {
  public var repo: String
  public var chart: String
  public var version: String
  public var namespace: String
  public var values: String
  /// Without a name Helm makes one up.
  public var name: String?
  public var forceConflicts: Bool

  public init(
    repo: String, chart: String, version: String, namespace: String, values: String, name: String? = nil,
    forceConflicts: Bool = false
  ) {
    self.repo = repo
    self.chart = chart
    self.version = version
    self.namespace = namespace
    self.values = values
    self.name = name
    self.forceConflicts = forceConflicts
  }
}

/// `helm upgrade`: the release, the chart as `<repository>/<chart>`, and the values as YAML text.
public struct HelmUpdateRequest: Equatable, Sendable {
  public var name: String
  public var namespace: String
  public var repo: String
  public var chart: String
  public var version: String
  public var values: String
  public var forceConflicts: Bool

  public init(
    name: String, namespace: String, repo: String, chart: String, version: String, values: String,
    forceConflicts: Bool = false
  ) {
    self.name = name
    self.namespace = namespace
    self.repo = repo
    self.chart = chart
    self.version = version
    self.values = values
    self.forceConflicts = forceConflicts
  }
}

/// `HelmAPI` over the control channel of the sidecar.
public struct HelmSidecarAPI: HelmAPI {
  private let messaging: any ShellMessaging

  public init(messaging: any ShellMessaging) {
    self.messaging = messaging
  }

  /// Asks a channel and returns the `response` of its `Result`, or throws the `error` of it.
  private func call(_ channel: String, _ payload: JSONValue) async throws -> JSONValue {
    let answer = try await messaging.request(channel, payload: payload)
    guard answer["callWasSuccessful"] == .bool(true) else {
      throw HelmError(Self.text(of: answer["error"]))
    }
    return answer["response"] ?? .null
  }

  static func text(of error: JSONValue?) -> String {
    switch error {
    case .string(let text)?: text
    case .object?: error?["message"]?.stringValue ?? error?["stderr"]?.stringValue ?? "Unknown error"
    default: "Unknown error"
    }
  }

  public func charts() async throws -> [HelmChart] {
    HelmChart.latest(fromTable: try await call(HelmChannels.charts, [:]))
  }

  public func versions(repo: String, chart: String) async throws -> [HelmChart] {
    HelmChart.versions(from: try await call(HelmChannels.chartVersions, ["repo": .string(repo), "chart": .string(chart)]))
  }

  private func chartPayload(repo: String, chart: String, version: String?) -> JSONValue {
    var payload: [String: JSONValue] = ["repo": .string(repo), "chart": .string(chart)]
    if let version { payload["version"] = .string(version) }
    return .object(payload)
  }

  public func readme(repo: String, chart: String, version: String?) async throws -> String {
    try await call(HelmChannels.chartReadme, chartPayload(repo: repo, chart: chart, version: version)).stringValue ?? ""
  }

  public func values(repo: String, chart: String, version: String?) async throws -> String {
    try await call(HelmChannels.chartValues, chartPayload(repo: repo, chart: chart, version: version)).stringValue ?? ""
  }

  public func releases(clusterId: String, namespace: String?) async throws -> [HelmRelease] {
    var payload: [String: JSONValue] = ["clusterId": .string(clusterId)]
    if let namespace { payload["namespace"] = .string(namespace) }
    guard case .array(let rows) = try await call(HelmChannels.listReleases, .object(payload)) else { return [] }
    return rows.compactMap(HelmRelease.init(json:))
  }

  public func release(clusterId: String, name: String, namespace: String) async throws -> HelmReleaseDetails {
    let response = try await call(
      HelmChannels.getRelease,
      ["clusterId": .string(clusterId), "releaseName": .string(name), "namespace": .string(namespace)])
    guard let details = HelmReleaseDetails(json: response) else { throw HelmError("The release has no details") }
    return details
  }

  private func releasePayload(_ clusterId: String, _ name: String, _ namespace: String) -> [String: JSONValue] {
    ["clusterId": .string(clusterId), "name": .string(name), "namespace": .string(namespace)]
  }

  public func history(clusterId: String, name: String, namespace: String) async throws -> [HelmReleaseRevision] {
    let response = try await call(HelmChannels.releaseHistory, .object(releasePayload(clusterId, name, namespace)))
    guard case .array(let rows) = response else { return [] }
    return rows.compactMap(HelmReleaseRevision.init(json:))
  }

  public func releaseValues(clusterId: String, name: String, namespace: String, all: Bool) async throws -> String {
    var payload = releasePayload(clusterId, name, namespace)
    payload["all"] = .bool(all)
    return try await call(HelmChannels.releaseValues, .object(payload)).stringValue ?? ""
  }

  public func install(clusterId: String, request: HelmInstallRequest) async throws -> HelmReleaseUpdate {
    var payload: [String: JSONValue] = [
      "clusterId": .string(clusterId), "chart": .string("\(request.repo)/\(request.chart)"),
      "version": .string(request.version), "namespace": .string(request.namespace),
      "values": .string(request.values), "forceConflicts": .bool(request.forceConflicts),
    ]
    if let name = request.name, !name.isEmpty { payload["name"] = .string(name) }
    guard let update = HelmReleaseUpdate(json: try await call(HelmChannels.install, .object(payload))) else {
      throw HelmError("Helm did not say which release it installed")
    }
    return update
  }

  public func update(clusterId: String, request: HelmUpdateRequest) async throws -> HelmReleaseUpdate {
    var payload = releasePayload(clusterId, request.name, request.namespace)
    payload["chart"] = .string("\(request.repo)/\(request.chart)")
    payload["version"] = .string(request.version)
    payload["values"] = .string(request.values)
    payload["forceConflicts"] = .bool(request.forceConflicts)
    guard let update = HelmReleaseUpdate(json: try await call(HelmChannels.update, .object(payload))) else {
      throw HelmError("Helm did not say which release it upgraded")
    }
    return update
  }

  public func rollback(clusterId: String, name: String, namespace: String, revision: Int) async throws {
    var payload = releasePayload(clusterId, name, namespace)
    payload["revision"] = .number(Double(revision))
    _ = try await call(HelmChannels.rollback, .object(payload))
  }

  public func delete(clusterId: String, name: String, namespace: String) async throws {
    _ = try await call(HelmChannels.delete, .object(releasePayload(clusterId, name, namespace)))
  }
}
