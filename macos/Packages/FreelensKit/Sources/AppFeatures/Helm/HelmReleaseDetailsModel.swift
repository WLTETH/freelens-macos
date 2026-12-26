/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation
import Observation

/// The details of a release (`ReleaseDetailsModel`): what Helm knows of it, and its values, which the
/// user can edit and save as an upgrade to the same version of the chart.
@MainActor
@Observable
public final class HelmReleaseDetailsModel {
  public let clusterId: String
  public let name: String
  public let namespace: String
  public private(set) var details: HelmReleaseDetails?
  public private(set) var loadingError: String?
  public var values = ""
  /// Shows only the values the user supplied, not the ones of the chart as well.
  public private(set) var onlyUserSuppliedValues = false
  public private(set) var isLoadingValues = false
  public private(set) var isSaving = false
  /// Whether `values` are the ones of the release. Saving other values, such as empty ones after a
  /// failed request, would upgrade the release without its configuration.
  public private(set) var hasLoadedValues = false
  /// Why the values did not load, or `nil`.
  public private(set) var valuesError: String?

  @ObservationIgnored private let api: any HelmAPI
  @ObservationIgnored private var valuesGeneration = 0

  public init(clusterId: String, name: String, namespace: String, api: any HelmAPI) {
    self.clusterId = clusterId
    self.name = name
    self.namespace = namespace
    self.api = api
  }

  /// Loads the details and the values side by side (`load`).
  public func load() async {
    async let valuesLoaded: Void = loadValues()
    do {
      details = try await api.release(clusterId: clusterId, name: name, namespace: namespace)
      loadingError = nil
    } catch {
      loadingError = HelmChartsModel.describe(error)
    }
    await valuesLoaded
  }

  public func setOnlyUserSuppliedValues(_ value: Bool) async {
    onlyUserSuppliedValues = value
    await loadValues()
  }

  /// Saving is possible: the release and its values are loaded. A view keeps its Save button off while
  /// this is false.
  public var canSave: Bool { details != nil && hasLoadedValues && !isLoadingValues && !isSaving }

  /// Reads the values again, which drops what the user typed. A later call makes an earlier one void.
  func loadValues() async {
    valuesGeneration += 1
    let mine = valuesGeneration
    isLoadingValues = true
    hasLoadedValues = false
    do {
      let text = try await api.releaseValues(
        clusterId: clusterId, name: name, namespace: namespace, all: !onlyUserSuppliedValues)
      guard mine == valuesGeneration else { return }
      values = text
      valuesError = nil
      hasLoadedValues = true
    } catch {
      guard mine == valuesGeneration else { return }
      values = ""
      valuesError = "Failed to load the values: \(HelmChartsModel.describe(error))"
    }
    isLoadingValues = false
  }

  /// Saves the values as an upgrade to the version the release has. The repository of the chart is
  /// the one that has that version of it. Returns the update, or throws the text of Helm. The Electron
  /// app waits without end when no repository has the chart; this one says so.
  public func save() async throws -> HelmReleaseUpdate {
    guard let release = details?.release else { throw HelmError("The release is not loaded") }
    guard canSave else { throw HelmError(valuesError ?? "The values are not loaded") }
    isSaving = true
    defer { isSaving = false }
    let versions = try await HelmReleaseVersions.versions(of: release, api: api)
    guard let repo = HelmReleaseVersions.repository(of: release, in: versions) else {
      throw HelmError("No active Helm repository has version \(release.version) of the chart \(release.chartName())")
    }
    let update = try await api.update(
      clusterId: clusterId,
      request: HelmUpdateRequest(
        name: release.name, namespace: release.namespace, repo: repo, chart: release.chartName(),
        version: release.version, values: values))
    await loadValues()
    return update
  }
}

/// The versions of the chart a release was made from, in every active repository
/// (`requestVersionsOfHelmChart`).
public enum HelmReleaseVersions {
  /// The versions of the charts of the release's name, newest first. A repository that fails to
  /// answer fails the list, as in the Electron app.
  public static func versions(of release: HelmRelease, api: any HelmAPI) async throws -> [HelmChart] {
    let name = release.chartName()
    let repositories = try await api.charts().filter { $0.name == name }.map(\.repo)
    var found: [HelmChart] = []
    for repo in repositories {
      found += try await api.versions(repo: repo, chart: name)
    }
    return HelmSemver.sortedNewestFirst(found) { $0.version }
  }

  /// The repository whose chart has the version of the release (`helmChartRepoInjectable`).
  public static func repository(of release: HelmRelease, in versions: [HelmChart]) -> String? {
    versions.first { $0.version == release.version }?.repo
  }
}

/// The revisions a release can go back to, and the choice of one (`ReleaseRollbackDialog`).
@MainActor
@Observable
public final class HelmRollbackModel: Identifiable {
  public let id = UUID()
  public let release: HelmRelease
  public private(set) var revisions: [HelmReleaseRevision] = []
  public private(set) var isLoading = true
  public private(set) var isRollingBack = false
  public private(set) var failure: String?
  public var selectedRevision: Int?
  /// Called after a rollback, so that the list of releases loads again (`rollback-release`).
  @ObservationIgnored public var onRolledBack: (@MainActor () async -> Void)?

  @ObservationIgnored private let api: any HelmAPI
  @ObservationIgnored private let clusterId: String

  public init(clusterId: String, release: HelmRelease, api: any HelmAPI) {
    self.clusterId = clusterId
    self.release = release
    self.api = api
  }

  public var selected: HelmReleaseRevision? { revisions.first { $0.revision == selectedRevision } }

  /// Lists the revisions, the newest first, and chooses the newest (`onOpen`).
  public func load() async {
    do {
      let history = try await api.history(clusterId: clusterId, name: release.name, namespace: release.namespace)
      revisions = history.sorted { $0.revision > $1.revision }
      selectedRevision = revisions.first?.revision
    } catch {
      failure = HelmChartsModel.describe(error)
    }
    isLoading = false
  }

  /// Rolls back to the chosen revision, and throws the text of Helm. It does nothing when there is
  /// no revision, which the dialog says as "No revisions to rollback".
  public func rollback() async throws {
    guard let revision = selected else { return }
    isRollingBack = true
    defer { isRollingBack = false }
    try await api.rollback(
      clusterId: clusterId, name: release.name, namespace: release.namespace, revision: revision.revision)
    await onRolledBack?()
  }
}
