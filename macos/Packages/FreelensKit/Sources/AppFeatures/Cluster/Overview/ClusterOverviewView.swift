/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import DesignSystem
import KubeKit
import SwiftUI

/// The overview of a cluster: the information strip, then the metrics blocks when the cluster has
/// metrics, then the warnings. `ClusterOverview` of the Electron app.
struct ClusterOverviewView: View {
  let frame: ClusterFrameModel
  let clusterId: String
  @State private var model: ClusterOverviewModel?

  var body: some View {
    Group {
      if let model {
        ClusterOverviewContent(frame: frame, model: model)
      } else {
        ProgressView().controlSize(.large)
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .onAppear { start() }
    .onDisappear { stop() }
    .onChange(of: frame.connectionGeneration) {
      stop()
      start()
    }
    .onChange(of: clusterId) {
      stop()
      start()
    }
    .navigationSubtitle("")
  }

  private func start() {
    guard model == nil, let session = frame.session(for: clusterId) else { return }
    let created = ClusterOverviewModel(clusterId: clusterId, session: session, frame: frame)
    created.start()
    model = created
  }

  private func stop() {
    model?.stop()
    model = nil
  }
}

private struct ClusterOverviewContent: View {
  let frame: ClusterFrameModel
  let model: ClusterOverviewModel

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 16) {
        if model.isLoaded {
          ClusterInfoStrip(model: model)
        }
        if !model.isLoaded {
          ProgressView()
            .controlSize(.large)
            .frame(maxWidth: .infinity, minHeight: 300)
            .accessibilityLabel("Loading")
        } else if frame.showsMetrics(model.clusterId) {
          ForEach(frame.overviewBlocks.sorted { $0.orderNumber < $1.orderNumber }) { block in
            block.content(model.clusterId)
          }
          ClusterIssuesView(frame: frame, model: model)
        } else {
          ClusterIssuesView(frame: frame, model: model)
        }
      }
      .padding(16)
    }
    .accessibilityIdentifier("cluster-overview-page")
  }
}

/// The facts of the cluster and of its nodes (`ClusterInfoStrip`).
struct ClusterInfoStrip: View {
  let model: ClusterOverviewModel

  private static let unknown = "unknown"

  var body: some View {
    let summary = model.summary
    let skew = summary.skew.hasSkew ? ClusterInfoSummary.describe(summary.skew, apiServerVersion: model.version) : []
    VStack(alignment: .leading, spacing: 12) {
      FlowLayout(spacing: 24) {
        Fact(label: "Kubernetes", value: model.version)
        Fact(label: "Distribution", value: model.distribution)
        Fact(label: "API server", value: apiServer)
        Fact(label: "Context", value: model.contextName.isEmpty ? Self.unknown : model.contextName)
      }
      FlowLayout(spacing: 24) {
        Fact(label: "Nodes ready", value: "\(summary.ready) / \(summary.total)")
        Fact(label: "Roles", value: ClusterInfoSummary.describeRoles(summary) ?? Self.unknown)
        Fact(
          label: "Kubelet", value: ClusterInfoSummary.formatDistinct(summary.kubeletVersions), warnings: skew)
        Fact(label: "OS", value: ClusterInfoSummary.formatDistinct(summary.osImages))
        Fact(label: "Platform", value: ClusterInfoSummary.formatDistinct(summary.platforms))
        Fact(label: "Runtime", value: ClusterInfoSummary.formatDistinct(summary.containerRuntimes))
      }
    }
    .padding(12)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    .accessibilityElement(children: .contain)
    .accessibilityLabel("Cluster information")
  }

  /// `…` while main is asked, `unknown` when it has no answer.
  private var apiServer: String {
    model.apiServerLoaded ? (model.apiServer ?? Self.unknown) : "…"
  }
}

private struct Fact: View {
  let label: String
  let value: String
  var warnings: [String] = []

  var body: some View {
    let warning = warnings.joined(separator: " ")
    VStack(alignment: .leading, spacing: 2) {
      Text(label)
        .font(.caption)
        .foregroundStyle(.secondary)
      HStack(spacing: 4) {
        if !warnings.isEmpty {
          Image(systemName: "exclamationmark.triangle.fill")
            .foregroundStyle(StatusTone.warning.fill)
            .help(warning)
            .accessibilityLabel(warning)
        }
        Text(value)
          .foregroundStyle(warnings.isEmpty ? Color.primary : StatusTone.warning.text)
          .lineLimit(1)
          .truncationMode(.middle)
          .textSelection(.enabled)
      }
      .help(value)
    }
    .accessibilityElement(children: .combine)
  }
}

/// The table of warnings of nodes and events (`ClusterIssues`).
struct ClusterIssuesView: View {
  let frame: ClusterFrameModel
  let model: ClusterOverviewModel
  @State private var sortOrder: [ColumnComparator<ClusterIssue>] = [
    ColumnComparator(columnId: ClusterIssues.SortBy.object.rawValue, order: .forward) {
      ClusterIssues.sortKey($0, by: .object)
    }
  ]
  @State private var selection: ClusterIssue.ID?

  var body: some View {
    let issues = model.issues
    if !model.eventsLoaded {
      ProgressView().controlSize(.large).frame(maxWidth: .infinity, minHeight: 200)
    } else if issues.isEmpty {
      VStack(spacing: 8) {
        Image(systemName: "checkmark.circle.fill")
          .font(.system(size: 44))
          .foregroundStyle(StatusTone.ok.fill)
        Text("No issues found").font(.title3.weight(.semibold))
        Text("Everything is fine in the Cluster").foregroundStyle(.secondary)
      }
      .frame(maxWidth: .infinity, minHeight: 240)
      .accessibilityElement(children: .combine)
    } else {
      VStack(alignment: .leading, spacing: 8) {
        Label("Warnings: \(issues.count)", systemImage: "exclamationmark.circle")
          .font(.headline)
        table(issues)
      }
    }
  }

  private var sortBy: ClusterIssues.SortBy {
    sortOrder.first.flatMap { ClusterIssues.SortBy(rawValue: $0.columnId) } ?? .object
  }

  private func rows(_ issues: [ClusterIssue]) -> [ClusterIssue] {
    ClusterIssues.sorted(issues, by: sortBy, ascending: sortOrder.first?.order != .reverse)
  }

  private func table(_ issues: [ClusterIssue]) -> some View {
    let shown = rows(issues)
    return Table(shown, selection: $selection, sortOrder: $sortOrder) {
      TableColumn("Message", sortUsing: ColumnComparator(columnId: "message", key: { _ in .none })) { issue in
        Text(issue.messageText).lineLimit(2).help(issue.messageText)
      }
      TableColumn(
        "Object",
        sortUsing: ColumnComparator(columnId: ClusterIssues.SortBy.object.rawValue) {
          ClusterIssues.sortKey($0, by: .object)
        }
      ) { issue in
        Text(issue.name).lineLimit(1).help(issue.name)
      }
      .width(min: 120, ideal: 220)
      TableColumn(
        "Type",
        sortUsing: ColumnComparator(columnId: ClusterIssues.SortBy.type.rawValue) {
          ClusterIssues.sortKey($0, by: .type)
        }
      ) { issue in
        Text(issue.kind).lineLimit(1)
      }
      .width(min: 60, ideal: 100)
      TableColumn(
        "Age",
        sortUsing: ColumnComparator(columnId: ClusterIssues.SortBy.age.rawValue) {
          ClusterIssues.sortKey($0, by: .age)
        }
      ) { issue in
        AgeText(creationTimestamp: issue.creationTimestamp)
      }
      .width(min: 50, ideal: 70, max: 100)
    }
    .frame(minHeight: min(CGFloat(shown.count) * 28 + 40, 480))
    .onChange(of: selection) { _, id in
      if let id, let issue = issues.first(where: { $0.id == id }) {
        frame.openObject(issue.target, model.clusterId)
      }
    }
  }
}
