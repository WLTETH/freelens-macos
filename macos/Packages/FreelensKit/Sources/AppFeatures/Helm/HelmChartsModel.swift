/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import DesignSystem
import Foundation
import Observation
import SidecarClient

/// The charts of the active repositories (`helmChartsInjectable`): loaded when the page opens, and
/// again when the repositories change.
@MainActor
@Observable
public final class HelmChartsModel {
  public private(set) var charts: [HelmChart] = []
  public private(set) var isLoaded = false
  public private(set) var failure: String?

  @ObservationIgnored private let api: any HelmAPI
  @ObservationIgnored private var loading: Task<Void, Never>?

  public init(api: any HelmAPI) {
    self.api = api
  }

  public var state: ListLoadState {
    if let failure { return .failed(message: failure) }
    return isLoaded ? .loaded : .loading
  }

  /// The chart a path of the page names: `/helm/charts/<repo>/<chart>`.
  public func chart(repo: String?, name: String?) -> HelmChart? {
    guard let repo, let name else { return nil }
    return charts.first { $0.name == name && $0.repo == repo }
  }

  /// Loads the charts, and loads them again whenever `repositoriesChanged` yields, until the task
  /// ends. The list that shows keeps its charts while it loads again.
  public func run(repositoriesChanged: AsyncThrowingStream<JSONValue, Error>? = nil) async {
    await reload()
    guard let repositoriesChanged else { return }
    do {
      for try await _ in repositoriesChanged {
        await reload()
      }
    } catch {
      // The channel ended: the list stays as it is.
    }
  }

  public func reload() async {
    if let loading {
      await loading.value
      return
    }
    let task = Task { @MainActor [api] in
      do {
        let loaded = try await api.charts()
        guard !Task.isCancelled else { return }
        charts = loaded
        failure = nil
      } catch {
        guard !Task.isCancelled else { return }
        failure = Self.describe(error)
      }
      isLoaded = true
    }
    loading = task
    await task.value
    loading = nil
  }

  static func describe(_ error: Error) -> String {
    (error as? HelmError)?.message ?? error.localizedDescription
  }
}

/// The details of a chart: its versions, which of them is chosen, and the readme of the chosen one
/// (`HelmChartDetails`).
@MainActor
@Observable
public final class HelmChartDetailsModel {
  public let chart: HelmChart
  public private(set) var versions: [HelmChart] = []
  public private(set) var isLoadingVersions = true
  public private(set) var readme = ""
  public private(set) var isLoadingReadme = false
  public private(set) var failure: String?
  private var picked: HelmChart?

  @ObservationIgnored private let api: any HelmAPI
  @ObservationIgnored private var readmeTask: Task<Void, Never>?

  public init(chart: HelmChart, api: any HelmAPI) {
    self.chart = chart
    self.api = api
  }

  /// The version the user chose, or the first (newest) one.
  public var selected: HelmChart? { picked ?? versions.first }

  /// The repository and the chart as the details title them: `Chart: bitnami/nginx`.
  public var title: String { "Chart: \(chart.fullName)" }

  public func load() async {
    do {
      versions = try await api.versions(repo: chart.repo, chart: chart.name)
    } catch {
      failure = HelmChartsModel.describe(error)
    }
    isLoadingVersions = false
    await loadReadme()
  }

  public func select(_ version: HelmChart) async {
    picked = version
    await loadReadme()
  }

  /// A chart that no version answers for has an empty readme, as a failed request does.
  private func loadReadme() async {
    readmeTask?.cancel()
    guard let selected else {
      readme = ""
      return
    }
    isLoadingReadme = true
    let api = api
    let task = Task { @MainActor in
      let text = (try? await api.readme(repo: selected.repo, chart: selected.name, version: selected.version)) ?? ""
      guard !Task.isCancelled else { return }
      readme = text
      isLoadingReadme = false
    }
    readmeTask = task
    await task.value
  }
}
