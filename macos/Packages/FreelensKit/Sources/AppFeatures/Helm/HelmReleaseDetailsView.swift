/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import DesignSystem
import Foundation
import KubeKit
import SwiftUI

/// The details of a release (`ReleaseDetailsDrawer`): its chart, status and values, the notes of
/// Helm, and the objects it made.
struct HelmReleaseDetailsView: View {
  let context: ResourceContext
  let menu: (HelmRelease) -> [ObjectMenuItem]
  let upgrade: (HelmRelease) -> Void
  let saved: () async -> Void
  let close: () -> Void
  @State private var model: HelmReleaseDetailsModel

  init(
    context: ResourceContext, api: any HelmAPI, namespace: String, name: String,
    menu: @escaping (HelmRelease) -> [ObjectMenuItem], upgrade: @escaping (HelmRelease) -> Void,
    saved: @escaping () async -> Void, close: @escaping () -> Void
  ) {
    self.context = context
    self.menu = menu
    self.upgrade = upgrade
    self.saved = saved
    self.close = close
    _model = State(
      initialValue: HelmReleaseDetailsModel(clusterId: context.clusterId, name: name, namespace: namespace, api: api))
  }

  var body: some View {
    let release = model.details?.release
    DetailPanel(
      title: model.name, actions: model.loadingError == nil ? (release.map(menu) ?? []) : [], onClose: close
    ) {
      if let error = model.loadingError {
        Text("Failed to load release: \(error)")
          .foregroundStyle(StatusTone.error.text)
          .accessibilityIdentifier("helm-release-detail-error")
      } else if let details = model.details {
        content(details)
      } else {
        ProgressView()
          .controlSize(.small)
          .frame(maxWidth: .infinity, minHeight: 120)
          .accessibilityLabel("Loading release")
      }
    }
    .task { await model.load() }
  }

  @ViewBuilder
  private func content(_ details: HelmReleaseDetails) -> some View {
    let release = details.release
    DetailRow("Chart") {
      HStack {
        Text(release.chart)
        Spacer()
        Button("Upgrade") { upgrade(release) }
          .buttonStyle(.borderedProminent)
          .accessibilityIdentifier("helm-release-upgrade-button")
      }
    }
    DetailRow("Updated") {
      if let date = release.updatedDate {
        Text("\(HelmUpdatedText.text(date, now: .now)) ago (\(date.formatted(date: .numeric, time: .standard)))")
      } else {
        Text("—")
      }
    }
    DetailRow("Namespace", value: release.namespace)
    DetailRow("Version", value: release.version)
    DetailRow("Status") {
      Badge(release.statusTitle, isExpandable: false, tone: HelmReleasesPage.tone(of: release.status))
    }
    values
    DetailSectionTitle("Notes")
    if !details.notes.isEmpty {
      Text(details.notes)
        .font(.system(.footnote, design: .monospaced))
        .textSelection(.enabled)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
    DetailSectionTitle("Resources")
    ForEach(details.groups) { group in
      resourceGroup(group)
    }
  }

  private var values: some View {
    @Bindable var model = model
    return VStack(alignment: .leading, spacing: 8) {
      DetailSectionTitle("Values")
      Toggle(
        "User-supplied values only",
        isOn: Binding { model.onlyUserSuppliedValues } set: { value in
          Task { await model.setOnlyUserSuppliedValues(value) }
        }
      )
      .disabled(model.isSaving)
      if let error = model.valuesError {
        Label(error, systemImage: "exclamationmark.triangle.fill")
          .foregroundStyle(StatusTone.error.text)
          .textSelection(.enabled)
          .accessibilityIdentifier("helm-release-values-error")
      }
      HelmValuesEditor(text: $model.values)
        .disabled(!model.hasLoadedValues)
        .frame(minHeight: 228)
        .opacity(model.isLoadingValues ? 0.5 : 1)
      Button {
        Task { await save() }
      } label: {
        if model.isSaving {
          Label("Saving...", systemImage: "arrow.up.circle")
        } else {
          Text("Save")
        }
      }
      .buttonStyle(.borderedProminent)
      .disabled(!model.canSave)
      .accessibilityIdentifier("helm-release-configuration-save-button")
    }
  }

  private func save() async {
    do {
      let update = try await model.save()
      context.resources.notifications?.showSuccess("Release \(update.name) successfully updated!")
      await saved()
    } catch {
      context.resources.notifications?.showError(
        HelmChartsModel.describe(error), title: "Unknown error occurred while updating release")
    }
  }

  /// A kind of objects the release made, with a link to the details of each that the app knows
  /// (`ResourceGroup`).
  private func resourceGroup(_ group: HelmReleaseResourceGroup) -> some View {
    VStack(alignment: .leading, spacing: 4) {
      DetailSectionTitle(group.kind, size: .subtitle)
      ForEach(Array(group.resources.enumerated()), id: \.offset) { _, resource in
        HStack {
          ResourceCells.link(
            resource.name,
            to: context.link(
              kind: resource.kind, apiVersion: resource.apiVersion, name: resource.name,
              namespace: resource.namespace),
            context: context)
          Spacer()
          if group.isNamespaced {
            Text(resource.namespace ?? "")
              .foregroundStyle(.secondary)
          }
        }
        Divider()
      }
    }
  }
}
