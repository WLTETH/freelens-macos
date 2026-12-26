/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation
import Observation

/// The install of a chart (`InstallChartModel`): the version, the namespace, an optional name of the
/// release and its values, which start as the values of the chart.
@MainActor
@Observable
public final class HelmInstallModel: Identifiable {
  public enum Phase: Equatable {
    case editing
    case installing
    case installed(HelmReleaseUpdate)
  }

  public let id = UUID()
  public let chart: HelmChart
  public var version: String
  public var namespace = "default"
  public var releaseName = ""
  public var forceConflicts = false
  /// The values in the editor.
  public private(set) var valuesState = HelmValuesState.loading
  /// The namespaces to choose from.
  public let namespaces: [String]
  public private(set) var versions: [HelmChart] = []
  public private(set) var phase = Phase.editing
  public private(set) var error: String?
  /// A YAML error from the editor of the values.
  public var configurationError: String?
  /// Called when the install made a release, so that the list of releases loads again.
  @ObservationIgnored public var onInstalled: (@MainActor (HelmReleaseUpdate) -> Void)?
  /// Called to open the new release (`navigateToInstalledRelease`).
  @ObservationIgnored public var onShowRelease: (@MainActor (HelmReleaseUpdate) -> Void)?
  /// Called to close the sheet or the tab.
  @ObservationIgnored public var close: @MainActor () -> Void = {}

  /// Values the user typed in an earlier run of the app, which replace those of the chart once.
  @ObservationIgnored var restoredValues: String?

  @ObservationIgnored private let api: any HelmAPI
  @ObservationIgnored let clusterId: String
  @ObservationIgnored private var valuesGeneration = 0

  public init(clusterId: String, chart: HelmChart, namespaces: [String] = [], api: any HelmAPI) {
    self.clusterId = clusterId
    self.chart = chart
    self.api = api
    self.namespaces = namespaces
    version = chart.version
  }

  /// The namespaces to offer: those of the cluster, and the one chosen when it is not among them.
  public var namespaceChoices: [String] {
    namespaces.contains(namespace) ? namespaces : [namespace] + namespaces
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

  /// What the values on show were loaded for: the chart at the chosen version.
  private var valuesSource: String { "\(chart.repo)/\(chart.name)@\(version)" }

  /// The install can start: the values of the chart are loaded, and the editor found no YAML error. A
  /// view or a dock tab that shows this model keeps the button off while this is false.
  public var canInstall: Bool {
    hasLoadedValues && phase == .editing && configurationError == nil
  }

  /// Loads the values of the chart at its version, and its versions (`load`).
  /// A view that shows again keeps the values it has, and what the user typed in them.
  public func load() async {
    async let list: Void = loadVersions()
    if !hasLoadedValues { await loadValues() }
    await list
  }

  private func loadVersions() async {
    versions = (try? await api.versions(repo: chart.repo, chart: chart.name)) ?? []
  }

  private func loadValues() async {
    valuesGeneration += 1
    let mine = valuesGeneration
    valuesState = .loading
    let source = valuesSource
    let version = version
    let result: HelmValuesState
    do {
      let text = try await api.values(repo: chart.repo, chart: chart.name, version: version)
      result = .loaded(source: source, text: restoredValues ?? text)
    } catch {
      result = .failure(error)
    }
    guard mine == valuesGeneration else { return }
    valuesState = result
    if result.isLoaded { restoredValues = nil }
    configurationError = nil
  }

  /// Chooses another version, and replaces the values with those of that version (`version.onChange`).
  public func select(version: String) async {
    guard phase == .editing, !version.isEmpty, version != self.version else { return }
    self.version = version
    restoredValues = nil
    await loadValues()
  }

  /// Installs the chart. The result shows in `phase`; a failure shows in `error`, with the text of
  /// Helm, and leaves everything as it was.
  public func install() async {
    // The request is built before the first await, from the state the user sees.
    guard canInstall, let snapshot = valuesState.snapshot, snapshot.source == valuesSource else { return }
    let request = HelmInstallRequest(
      repo: chart.repo, chart: chart.name, version: version, namespace: namespace,
      values: snapshot.text, name: releaseName.isEmpty ? nil : releaseName, forceConflicts: forceConflicts)
    phase = .installing
    error = nil
    do {
      let update = try await api.install(clusterId: clusterId, request: request)
      phase = .installed(update)
      onInstalled?(update)
    } catch {
      self.error = HelmChartsModel.describe(error)
      phase = .editing
    }
  }

  public func showInstalledRelease() {
    guard case .installed(let update) = phase else { return }
    onShowRelease?(update)
    close()
  }
}

/// The upgrade of a release (`UpgradeChartModel`): a version of its chart, the values, which start
/// as the ones the release has, and whether to force conflicts.
@MainActor
@Observable
public final class HelmUpgradeModel: Identifiable {
  public enum Phase: Equatable {
    case loading
    case editing
    case upgrading
    case upgraded(HelmReleaseUpdate)
  }

  public let id = UUID()
  public let release: HelmRelease
  public private(set) var versions: [HelmChart] = []
  public private(set) var selectedVersion: HelmChart?
  /// The values in the editor.
  public private(set) var valuesState = HelmValuesState.loading
  public var forceConflicts = false
  public var configurationError: String?
  public private(set) var phase = Phase.loading
  public private(set) var error: String?
  @ObservationIgnored public var onUpgraded: (@MainActor (HelmReleaseUpdate) -> Void)?
  @ObservationIgnored public var close: @MainActor () -> Void = {}

  @ObservationIgnored private let api: any HelmAPI
  @ObservationIgnored let clusterId: String
  @ObservationIgnored private var loadGeneration = 0

  /// The text of the editor. It is empty until the values load, and typing changes nothing then.
  public var values: String {
    get { valuesState.text }
    set { valuesState.edit(newValue) }
  }

  public var hasLoadedValues: Bool { valuesState.isLoaded }
  /// Why the values of the release did not load, or `nil`.
  public var valuesError: String? { valuesState.error }

  private var valuesSource: String { "\(release.namespace)/\(release.name) all=true" }

  public init(clusterId: String, release: HelmRelease, api: any HelmAPI) {
    self.clusterId = clusterId
    self.release = release
    self.api = api
  }

  /// The text of a version in the choice: `bitnami/nginx-18.2.4`.
  public func title(of version: HelmChart) -> String {
    "\(version.repo)/\(release.chartName())-\(version.version)"
  }

  /// The upgrade can start: the release is loaded, a version is chosen and the editor found no
  /// YAML error. A release that was upgraded can be upgraded again, as the tab of the dock stays.
  public var canUpgrade: Bool {
    let isIdle: Bool
    switch phase {
    case .editing, .upgraded: isIdle = true
    case .loading, .upgrading: isIdle = false
    }
    return isIdle && hasLoadedValues && selectedVersion != nil && configurationError == nil
  }

  /// Chooses the version to upgrade to. It does nothing during the upgrade, which has taken its version.
  public func select(_ version: HelmChart) {
    guard phase != .upgrading else { return }
    selectedVersion = version
  }

  /// Loads the versions of the chart of the release and the values it has (`upgradeChartModel`).
  /// It does nothing during an upgrade.
  public func load() async {
    guard phase != .upgrading else { return }
    loadGeneration += 1
    let mine = loadGeneration
    valuesState = .loading
    phase = .loading
    let source = valuesSource
    async let stored = Result {
      try await api.releaseValues(clusterId: clusterId, name: release.name, namespace: release.namespace, all: true)
    }
    var loadedVersions: [HelmChart] = []
    var versionsError: String?
    do {
      loadedVersions = try await HelmReleaseVersions.versions(of: release, api: api)
    } catch {
      versionsError = HelmChartsModel.describe(error)
    }
    let result = await stored
    // A later load took over while this one waited.
    guard mine == loadGeneration else { return }
    versions = loadedVersions
    error = versionsError
    selectedVersion = versions.first
    switch result {
    case .success(let text): valuesState = .loaded(source: source, text: text)
    case .failure(let failure): valuesState = .failure(failure)
    }
    phase = .editing
  }

  /// Loads unless the values are here: a view that shows again keeps what the user typed.
  public func loadOnce() async {
    if !hasLoadedValues { await load() }
  }

  /// Upgrades the release to the chosen version with the values. A failure shows in `error`.
  public func upgrade() async {
    guard let version = selectedVersion else {
      error = "No selected version"
      return
    }
    // The request is built before the first await, from the state the user sees.
    guard canUpgrade, let snapshot = valuesState.snapshot, snapshot.source == valuesSource else { return }
    let request = HelmUpdateRequest(
      name: release.name, namespace: release.namespace, repo: version.repo, chart: release.chartName(),
      version: version.version, values: snapshot.text, forceConflicts: forceConflicts)
    phase = .upgrading
    error = nil
    do {
      let update = try await api.update(clusterId: clusterId, request: request)
      phase = .upgraded(update)
      onUpgraded?(update)
    } catch {
      self.error = HelmChartsModel.describe(error)
      phase = .editing
    }
  }
}
