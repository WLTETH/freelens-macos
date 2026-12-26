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
  /// The values in the editor.
  public private(set) var valuesState = HelmValuesState.loading
  /// Shows only the values the user supplied, not the ones of the chart as well.
  public private(set) var onlyUserSuppliedValues = false
  public private(set) var isSaving = false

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

  /// The text of the editor. It is empty until the values load, and typing changes nothing then.
  public var values: String {
    get { valuesState.text }
    set { valuesState.edit(newValue) }
  }

  public var isLoadingValues: Bool { valuesState.isLoading }
  public var hasLoadedValues: Bool { valuesState.isLoaded }
  /// Why the values did not load, or `nil`.
  public var valuesError: String? { valuesState.error }

  /// What the values on show were loaded for: this release, with all values or the user's only.
  private var valuesSource: String { "\(namespace)/\(name) all=\(!onlyUserSuppliedValues)" }

  /// The choice between all values and the user's own does nothing during a save, which reads them.
  public func setOnlyUserSuppliedValues(_ value: Bool) async {
    guard !isSaving else { return }
    onlyUserSuppliedValues = value
    await loadValues()
  }

  /// Saving is possible: the release and its values are loaded, and no save runs. A view keeps its Save
  /// button off while this is false.
  public var canSave: Bool { details != nil && hasLoadedValues && !isSaving }

  /// Reads the values again, which drops what the user typed. A later call makes an earlier one void.
  func loadValues() async {
    valuesGeneration += 1
    let mine = valuesGeneration
    valuesState = .loading
    let source = valuesSource
    let all = !onlyUserSuppliedValues
    let result: HelmValuesState
    do {
      result = .loaded(
        source: source, text: try await api.releaseValues(clusterId: clusterId, name: name, namespace: namespace, all: all))
    } catch {
      result = .failure(error)
    }
    guard mine == valuesGeneration else { return }
    valuesState = result
  }

  /// Saves the values as an upgrade to the version the release has. The repository of the chart is
  /// the one that has that version of it. Returns the update, or throws the text of Helm. The Electron
  /// app waits without end when no repository has the chart; this one says so.
  public func save() async throws -> HelmReleaseUpdate {
    // Everything the save needs is taken before the first await: what the user typed, and what it was
    // loaded for. Nothing read after an await can change what is sent.
    guard let release = details?.release else { throw HelmError("The release is not loaded") }
    guard !isSaving, let snapshot = valuesState.snapshot, snapshot.source == valuesSource else {
      throw HelmError(valuesError ?? "The values are not loaded")
    }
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
        version: release.version, values: snapshot.text))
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
