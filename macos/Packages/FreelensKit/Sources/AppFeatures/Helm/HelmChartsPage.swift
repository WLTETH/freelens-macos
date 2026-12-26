/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import DesignSystem
import Foundation
import SidecarClient
import SwiftUI

/// Helm > Charts (`HelmCharts`): the charts of the active repositories, and the details of one
/// with its versions and readme.
struct HelmChartsPage: View {
  let context: ResourceContext
  let api: any HelmAPI
  @State private var model: HelmChartsModel

  init(context: ResourceContext, api: any HelmAPI) {
    self.context = context
    self.api = api
    _model = State(initialValue: HelmChartsModel(api: api))
  }

  private var parameters: [String] { HelmRoutes.parameters(of: context.page, after: HelmRoutes.charts) }

  private var selected: HelmChart? {
    model.chart(repo: parameters.first, name: parameters.dropFirst().first)
  }

  var body: some View {
    let selected = selected
    HelmListPage(
      context: context, title: "Helm Charts", tableId: "helm_charts", searchPrompt: "Search Helm Charts...",
      items: model.charts, state: model.state, columns: Self.columns, searchFilters: Self.searchFilters,
      rowName: { $0.name }, detailID: selected?.id,
      setDetail: { id in
        // A click on the chart that shows closes it (`onDetails`).
        if let id, let chart = model.charts.first(where: { $0.id == id }) {
          context.navigate(toPage: HelmRoutes.chart(repo: chart.repo, name: chart.name))
        } else {
          context.navigate(toPage: HelmRoutes.charts)
        }
      }
    )
    .helmDetailPane(isPresented: selected != nil) {
      if let selected {
        HelmChartDetailsView(chart: selected, api: api, install: { chartVersion in install(chartVersion) }) {
          context.navigate(toPage: HelmRoutes.charts)
        }
        .id(selected.id)
      }
    }
    .helmEditors(context: context, api: api, host: editors)
    .task(id: context.clusterId) {
      let changes = try? await context.resources.messaging?.messages(on: HelmChannels.repositoriesChanged)
      await model.run(repositoriesChanged: changes)
    }
  }

  @State private var editors = HelmEditorHost()

  /// Opens the install of a version of the chart, and closes the details (`install`).
  private func install(_ chart: HelmChart) {
    context.navigate(toPage: HelmRoutes.charts)
    editors.present(
      install: HelmInstallModel(
        clusterId: context.clusterId, chart: chart, namespaces: context.session.selection.allNamespaces, api: api),
      context: context)
  }

  // MARK: Columns

  enum Column {
    static let icon = "icon"
    static let name = "name"
    static let description = "description"
    static let version = "version"
    static let appVersion = "app-version"
    static let repo = "repo"
  }

  static let searchFilters: [SearchFilter<HelmChart>] = [
    { [$0.name] }, { [$0.version] }, { [$0.appVersion ?? ""] }, { $0.keywords },
  ]

  static var columns: [ListColumn<HelmChart>] {
    [
      ListColumn(id: Column.name, title: "Name", minWidth: 140, idealWidth: 220, sortKey: { .text($0.name) }) { chart in
        HStack(spacing: 8) {
          HelmChartIconView(imageUrl: chart.icon)
          ResourceCells.text(chart.name)
        }
      },
      ListColumn(id: Column.description, title: "Description", minWidth: 160, idealWidth: 360) { chart in
        ResourceCells.text(chart.description)
      },
      ListColumn(id: Column.version, title: "Version", minWidth: 60, idealWidth: 90) { chart in
        ResourceCells.text(chart.version)
      },
      ListColumn(id: Column.appVersion, title: "App Version", minWidth: 70, idealWidth: 100) { chart in
        ResourceCells.text(chart.appVersion ?? "")
      },
      ListColumn(id: Column.repo, title: "Repository", minWidth: 80, idealWidth: 120, sortKey: { .text($0.repo) }) {
        chart in
        ResourceCells.text(chart.repo)
      },
    ]
  }
}

/// The details of a chart (`HelmChartDetails`).
struct HelmChartDetailsView: View {
  let chart: HelmChart
  let install: (HelmChart) -> Void
  let close: () -> Void
  @State private var model: HelmChartDetailsModel

  init(chart: HelmChart, api: any HelmAPI, install: @escaping (HelmChart) -> Void, close: @escaping () -> Void) {
    self.chart = chart
    self.install = install
    self.close = close
    _model = State(initialValue: HelmChartDetailsModel(chart: chart, api: api))
  }

  var body: some View {
    DetailPanel(title: model.title, onClose: close) {
      if model.isLoadingVersions {
        ProgressView()
          .controlSize(.small)
          .frame(maxWidth: .infinity, minHeight: 120)
          .accessibilityLabel("Loading chart")
          .accessibilityIdentifier("spinner-for-chart-details")
      } else {
        introduction
        readme
      }
    }
    .task(id: chart.id) { await model.load() }
  }

  private var introduction: some View {
    HStack(alignment: .top, spacing: 12) {
      HelmChartIconView(imageUrl: chart.icon, size: 48)
      VStack(alignment: .leading, spacing: 0) {
        HStack(alignment: .firstTextBaseline) {
          Text(chart.description)
            .textSelection(.enabled)
            .accessibilityIdentifier("selected-chart-description")
          Spacer()
          Button("Install") {
            if let version = model.selected { install(version) }
          }
          .buttonStyle(.borderedProminent)
          .disabled(model.selected == nil)
          .accessibilityIdentifier("install-chart-for-\(chart.repo)-\(chart.name)")
        }
        .padding(.bottom, 4)
        DetailRow("Version") { versionMenu }
        DetailRow("Home") {
          if let home = chart.home, let url = URL(string: home) {
            Link(home, destination: url)
          } else {
            Text(chart.home ?? "—")
          }
        }
        DetailRow("Maintainers") {
          VStack(alignment: .leading, spacing: 2) {
            ForEach(chart.maintainers, id: \.name) { Text($0.title) }
          }
        }
        DetailLabelsRow("Keywords", labels: chart.keywords)
      }
    }
  }

  /// The choice of a version, in which a deprecated one is dimmed and cannot be chosen
  /// (`isOptionDisabled`).
  private var versionMenu: some View {
    Menu {
      ForEach(model.versions) { version in
        Button {
          Task { await model.select(version) }
        } label: {
          Text(version.deprecated ? "\(version.version) (deprecated)" : version.version)
        }
        .disabled(version.deprecated)
      }
    } label: {
      Text(model.selected?.version ?? "")
    }
    .menuStyle(.button)
    .fixedSize()
    .accessibilityLabel("Version")
  }

  @ViewBuilder private var readme: some View {
    if model.isLoadingReadme {
      ProgressView()
        .controlSize(.small)
        .frame(maxWidth: .infinity, minHeight: 80)
        .accessibilityLabel("Loading readme")
    } else {
      HelmMarkdownView(markdown: model.readme)
        .padding(.top, 12)
    }
  }
}
