/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation
import Synchronization

@testable import AppFeatures
@testable import SidecarClient

/// The samples in `macos/contract/fixtures/helm/`, which the TypeScript tests of the channels read too.
enum HelmFixtures {
  static let directory = URL(filePath: #filePath)
    .deletingLastPathComponent()  // Helm
    .deletingLastPathComponent()  // AppFeaturesTests
    .deletingLastPathComponent()  // Tests
    .deletingLastPathComponent()  // FreelensKit
    .deletingLastPathComponent()  // Packages
    .deletingLastPathComponent()  // macos
    .appending(path: "contract/fixtures/helm")

  struct Sample {
    let channel: String
    let request: JSONValue
    let response: JSONValue
  }

  static func sample(_ name: String) throws -> Sample {
    let json = try JSONValue.parse(try Data(contentsOf: directory.appending(path: "\(name).json")))
    return Sample(
      channel: json["channel"]?.stringValue ?? "", request: json["request"] ?? .null, response: json["response"] ?? .null)
  }

  static var names: [String] {
    let files = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
    return files.filter { $0.hasSuffix(".json") }.map { String($0.dropLast(5)) }.sorted()
  }
}

/// A `HelmAPI` that answers from lists, and records what it was asked.
final class FakeHelmAPI: HelmAPI {
  struct State {
    var charts: [HelmChart] = []
    var versions: [String: [HelmChart]] = [:]
    var releases: [HelmRelease] = []
    var releasesByNamespace: [String: [HelmRelease]] = [:]
    var history: [HelmReleaseRevision] = []
    var failure: String?
    /// With a failure set, only the calls that start with one of these fail; all of them when empty.
    var failOnly: [String] = []
    var details: HelmReleaseDetails?
    /// The next answers of the values requests (`values` and `release-values`), in the order they are
    /// asked. A request waits `delay` before it answers, so that a test can make one finish late.
    var scripts: [Script] = []
    /// How long `update` waits before it answers.
    var updateDelay: Duration = .zero
    var calls: [String] = []
    var installs: [HelmInstallRequest] = []
    var updates: [HelmUpdateRequest] = []
    var rollbacks: [Int] = []
    var deleted: [String] = []
  }

  struct Script {
    var delay: Duration = .zero
    var text: String?
  }

  let state = Mutex(State())

  /// The scripted answer of a values request, or `nil` for the default one.
  private func scripted() async throws -> String? {
    guard let script = state.withLock({ $0.scripts.isEmpty ? nil : $0.scripts.removeFirst() }) else { return nil }
    try await Task.sleep(for: script.delay)
    guard let text = script.text else { throw HelmError("values script failed") }
    return text
  }

  private func record(_ call: String) throws {
    try state.withLock { state in
      state.calls.append(call)
      if let failure = state.failure, state.failOnly.isEmpty || state.failOnly.contains(where: call.hasPrefix) {
        throw HelmError(failure)
      }
    }
  }

  func charts() async throws -> [HelmChart] {
    try record("charts")
    return state.withLock { $0.charts }
  }

  func versions(repo: String, chart: String) async throws -> [HelmChart] {
    try record("versions \(repo)/\(chart)")
    return state.withLock { $0.versions["\(repo)/\(chart)"] ?? [] }
  }

  func readme(repo: String, chart: String, version: String?) async throws -> String {
    try record("readme \(repo)/\(chart)@\(version ?? "")")
    return "# \(chart) \(version ?? "")"
  }

  func values(repo: String, chart: String, version: String?) async throws -> String {
    try record("values \(repo)/\(chart)@\(version ?? "")")
    if let text = try await scripted() { return text }
    return "replicaCount: \(version ?? "")\n"
  }

  func releases(clusterId: String, namespace: String?) async throws -> [HelmRelease] {
    try record("releases \(namespace ?? "*")")
    return state.withLock { state in
      namespace.map { state.releasesByNamespace[$0] ?? [] } ?? state.releases
    }
  }

  func release(clusterId: String, name: String, namespace: String) async throws -> HelmReleaseDetails {
    try record("release \(namespace)/\(name)")
    guard let details = state.withLock({ $0.details }) else { throw HelmError("not used") }
    return details
  }

  func history(clusterId: String, name: String, namespace: String) async throws -> [HelmReleaseRevision] {
    try record("history \(namespace)/\(name)")
    return state.withLock { $0.history }
  }

  func releaseValues(clusterId: String, name: String, namespace: String, all: Bool) async throws -> String {
    try record("release-values \(namespace)/\(name) all=\(all)")
    if let text = try await scripted() { return text }
    return all ? "all: true\n" : "user: true\n"
  }

  func install(clusterId: String, request: HelmInstallRequest) async throws -> HelmReleaseUpdate {
    try record("install")
    state.withLock { $0.installs.append(request) }
    return HelmReleaseUpdate(log: "NAME: \(request.name ?? "generated")", name: request.name ?? "generated", namespace: request.namespace)
  }

  func update(clusterId: String, request: HelmUpdateRequest) async throws -> HelmReleaseUpdate {
    try record("update")
    try await Task.sleep(for: state.withLock { $0.updateDelay })
    state.withLock { $0.updates.append(request) }
    return HelmReleaseUpdate(log: "ok", name: request.name, namespace: request.namespace)
  }

  func rollback(clusterId: String, name: String, namespace: String, revision: Int) async throws {
    try record("rollback")
    state.withLock { $0.rollbacks.append(revision) }
  }

  func delete(clusterId: String, name: String, namespace: String) async throws {
    try record("delete")
    state.withLock { $0.deleted.append("\(namespace)/\(name)") }
  }
}
