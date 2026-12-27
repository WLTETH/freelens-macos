/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import DesignSystem
import SwiftUI

/// The install of a chart (`InstallChart`): the version, the namespace, the name of the release, the
/// values, and the result with the notes of Helm. It shows in a sheet, or in a tab of the dock.
public struct HelmInstallView: View {
  let model: HelmInstallModel
  var showsCancel = false
  @State private var showsNotes = false

  public init(model: HelmInstallModel) {
    self.model = model
  }

  init(model: HelmInstallModel, showsCancel: Bool) {
    self.model = model
    self.showsCancel = showsCancel
  }

  public var body: some View {
    Group {
      if case .installed(let update) = model.phase {
        done(update)
      } else {
        form
      }
    }
    .task { await model.load() }
  }

  private var form: some View {
    @Bindable var model = model
    return VStack(alignment: .leading, spacing: 12) {
      Text("Helm Install: \(model.chart.fullName)")
        .font(.title3.weight(.semibold))
        .accessibilityAddTraits(.isHeader)
      HStack(spacing: 10) {
        Picker("Version", selection: Binding { model.version } set: { value in Task { await model.select(version: value) } }) {
          ForEach(versionChoices(model), id: \.self) { Text($0).tag($0) }
        }
        .fixedSize()
        .disabled(model.phase != .editing)
        Picker("Namespace", selection: $model.namespace) {
          ForEach(model.namespaceChoices, id: \.self) { Text($0).tag($0) }
        }
        .fixedSize()
        TextField("Name (optional)", text: $model.releaseName)
          .textFieldStyle(.roundedBorder)
          .frame(maxWidth: 200)
          .help("Release name")
          .onChange(of: model.releaseName) { _, value in
            if value.count > 50 { model.releaseName = String(value.prefix(50)) }
          }
        Toggle("Force conflicts", isOn: $model.forceConflicts)
      }
      if let error = model.configurationError ?? model.valuesError ?? model.error {
        Label(error, systemImage: "exclamationmark.triangle.fill")
          .foregroundStyle(StatusTone.error.text)
          .textSelection(.enabled)
      }
      ZStack {
        HelmValuesEditor(text: $model.values) { model.configurationError = $0 }
          .disabled(!model.hasLoadedValues)
          .opacity(model.isLoadingValues ? 0 : 1)
        if model.isLoadingValues {
          ProgressView().controlSize(.small).accessibilityLabel("Loading values")
        }
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity)
      HStack {
        Spacer()
        if showsCancel {
          Button("Cancel", role: .cancel) { model.close() }
            .keyboardShortcut(.cancelAction)
        }
        Button {
          Task { await model.install() }
        } label: {
          if model.phase == .installing {
            Label("Installing...", systemImage: "arrow.down.circle")
          } else {
            Text("Install")
          }
        }
        .buttonStyle(.borderedProminent)
        .disabled(!model.canInstall)
      }
    }
    .padding(16)
  }

  /// The versions to choose from, with the one in use even when the list has not arrived.
  private func versionChoices(_ model: HelmInstallModel) -> [String] {
    let versions = model.versions.map(\.version)
    return versions.contains(model.version) ? versions : [model.version] + versions
  }

  private func done(_ update: HelmReleaseUpdate) -> some View {
    VStack(spacing: 12) {
      Image(systemName: "checkmark.circle.fill")
        .font(.system(size: 40))
        .foregroundStyle(StatusTone.success.text)
        .accessibilityHidden(true)
      Text("Installation complete!")
        .font(.title3)
      HStack {
        Button("View Helm Release") { model.showInstalledRelease() }
          .buttonStyle(.borderedProminent)
          .keyboardShortcut(.defaultAction)
        Button("Show Notes") { showsNotes = true }
        if showsCancel {
          Button("Close") { model.close() }
        }
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .padding(16)
    .sheet(isPresented: $showsNotes) {
      HelmLogSheet(title: "Helm Chart Install", log: update.log)
    }
  }
}

/// The upgrade of a release (`UpgradeChart`): the version to upgrade to, the values and whether to force
/// conflicts.
public struct HelmUpgradeView: View {
  let model: HelmUpgradeModel
  var showsCancel = false

  public init(model: HelmUpgradeModel) {
    self.model = model
  }

  init(model: HelmUpgradeModel, showsCancel: Bool) {
    self.model = model
    self.showsCancel = showsCancel
  }

  public var body: some View {
    @Bindable var model = model
    return VStack(alignment: .leading, spacing: 12) {
      Text("Helm Upgrade: \(model.release.name)")
        .font(.title3.weight(.semibold))
        .accessibilityAddTraits(.isHeader)
      HStack(spacing: 10) {
        LabeledContent("Release") { Badge(model.release.name, isExpandable: false) }
        LabeledContent("Namespace") { Badge(model.release.namespace, isExpandable: false) }
        LabeledContent("Version") { Badge(model.release.version, isExpandable: false) }
        Picker(
          "Upgrade version",
          selection: Binding { model.selectedVersion?.id } set: { id in
            if let version = model.versions.first(where: { $0.id == id }) { model.select(version) }
          }
        ) {
          ForEach(model.versions) { version in
            Text(model.title(of: version)).tag(Optional(version.id))
          }
        }
        .fixedSize()
        .disabled(model.versions.isEmpty || model.phase == .upgrading)
        Toggle("Force conflicts", isOn: $model.forceConflicts)
      }
      if let error = model.configurationError ?? model.valuesError ?? model.error {
        Label(error, systemImage: "exclamationmark.triangle.fill")
          .foregroundStyle(StatusTone.error.text)
          .textSelection(.enabled)
      }
      if case .upgraded(let update) = model.phase {
        Label("Release \(update.name) successfully upgraded.", systemImage: "checkmark.circle.fill")
          .foregroundStyle(StatusTone.success.text)
      }
      ZStack {
        HelmValuesEditor(text: $model.values) { model.configurationError = $0 }
          .disabled(!model.hasLoadedValues)
          .opacity(model.phase == .loading ? 0 : 1)
        if model.phase == .loading {
          ProgressView().controlSize(.small).accessibilityLabel("Loading values")
        }
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity)
      HStack {
        Spacer()
        if showsCancel {
          Button("Close", role: .cancel) { model.close() }
            .keyboardShortcut(.cancelAction)
        }
        Button {
          Task { await model.upgrade() }
        } label: {
          if model.phase == .upgrading {
            Label("Updating..", systemImage: "arrow.up.circle")
          } else {
            Text("Upgrade")
          }
        }
        .buttonStyle(.borderedProminent)
        .disabled(!model.canUpgrade)
      }
    }
    .padding(16)
    .task { await model.loadOnce() }
  }
}

/// The text of Helm after an install (`LogsDialog`).
struct HelmLogSheet: View {
  let title: String
  let log: String
  @Environment(\.dismiss) private var dismiss

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      Text(title).font(.title3.weight(.semibold))
      ScrollView {
        Text(log)
          .font(.system(.callout, design: .monospaced))
          .textSelection(.enabled)
          .frame(maxWidth: .infinity, alignment: .leading)
      }
      .padding(8)
      .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 6))
      HStack {
        Spacer()
        Button("Close") { dismiss() }
          .keyboardShortcut(.defaultAction)
      }
    }
    .padding(16)
    .frame(minWidth: 560, minHeight: 320)
  }
}

/// The choice of the revision to roll a release back to (`ReleaseRollbackDialog`).
struct HelmRollbackView: View {
  let model: HelmRollbackModel
  let notifications: NotificationStore?
  let close: () -> Void

  var body: some View {
    @Bindable var model = model
    return VStack(alignment: .leading, spacing: 14) {
      Text("Rollback \(model.release.name)")
        .font(.title3.weight(.semibold))
        .accessibilityAddTraits(.isHeader)
      if model.isLoading {
        ProgressView().controlSize(.small).accessibilityLabel("Loading revisions")
      } else if model.revisions.isEmpty {
        Text(model.failure ?? "No revisions to rollback.")
      } else {
        Picker("Revision", selection: $model.selectedRevision) {
          ForEach(model.revisions) { revision in
            Text(revision.title()).tag(Optional(revision.revision))
          }
        }
      }
      HStack {
        Spacer()
        Button("Cancel", role: .cancel) { close() }
          .keyboardShortcut(.cancelAction)
        Button {
          Task {
            do {
              try await model.rollback()
              close()
            } catch {
              notifications?.showError(HelmChartsModel.describe(error), title: "Unknown error occurred while rolling back release")
            }
          }
        } label: {
          if model.isRollingBack {
            Label("Rollback", systemImage: "clock.arrow.circlepath")
          } else {
            Text("Rollback")
          }
        }
        .buttonStyle(.borderedProminent)
        .disabled(model.selected == nil || model.isRollingBack)
      }
    }
    .padding(16)
    .frame(minWidth: 520)
    .task { await model.load() }
  }
}
