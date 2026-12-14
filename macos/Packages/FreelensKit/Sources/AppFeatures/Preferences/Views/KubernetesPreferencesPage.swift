/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import AppKit
import DesignSystem
import SwiftUI

/// The Kubernetes tab (`preference-items/kubernetes` and the Helm Charts block of
/// `helm-charts/child-features/preferences`).
struct KubernetesPreferencesPage: View {
  let model: PreferencesModel

  private var preferences: UserPreferences { model.preferences }

  var body: some View {
    PreferencePage {
      Section("Kubectl") {
        Toggle(isOn: model.binding(\.downloadKubectlBinaries, PreferenceChange.downloadKubectlBinaries)) {
          Text("Kubectl binary download")
          Text("Download kubectl binaries matching the Kubernetes cluster version")
        }
        Picker(
          "Download mirror", selection: model.binding(\.downloadMirror, PreferenceChange.downloadMirror)
        ) {
          ForEach(DownloadMirror.ids, id: \.self) { id in
            Text(DownloadMirror.label(id)).tag(id)
          }
        }
        .disabled(!preferences.downloadKubectlBinaries)
        if preferences.downloadMirror == DownloadMirror.customId {
          LabeledContent {
            VStack(alignment: .leading, spacing: 4) {
              TextField(
                "Custom mirror URL",
                text: model.binding(\.downloadCustomMirror, PreferenceChange.downloadCustomMirror),
                prompt: Text("https://artifacts.example.com/kubernetes/kubectl")
              )
              .labelsHidden()
              .textFieldStyle(.roundedBorder)
              .frame(minWidth: 280, idealWidth: 360)
              if !preferences.downloadCustomMirror.isEmpty, !URLRules.isUrl(preferences.downloadCustomMirror) {
                Text("Wrong url format").font(.callout).foregroundStyle(StatusTone.error.text)
              }
            }
          } label: {
            Text("Custom mirror URL")
            Text("The base URL of your mirror. Freelens fills in the version and platform path.")
          }
          .disabled(!preferences.downloadKubectlBinaries)
        }
        LabeledContent {
          PathField(
            label: "Directory for binaries", prompt: model.defaultBinariesDirectory,
            value: preferences.downloadBinariesPath ?? "", model: model
          ) { model.change(.downloadBinariesPath($0)) }
        } label: {
          Text("Directory for binaries")
          Text("The directory to download binaries into.")
        }
        .disabled(!preferences.downloadKubectlBinaries)
        LabeledContent {
          PathField(
            label: "Path to kubectl binary", prompt: model.defaultKubectlDirectory,
            value: preferences.kubectlBinariesPath ?? "", model: model
          ) { model.change(.kubectlBinariesPath($0)) }
        } label: {
          Text("Path to kubectl binary")
          Text("The path to the kubectl binary. Defaults to the bundled version.")
        }
        .disabled(preferences.downloadKubectlBinaries)
      }

      Section("Helm") {
        LabeledContent {
          PathField(
            label: "Path to helm binary", prompt: model.bundledHelmPath, value: preferences.helmBinariesPath ?? "",
            model: model
          ) { model.change(.helmBinariesPath($0)) }
        } label: {
          Text("Path to helm binary")
          Text("The path to the helm binary. Defaults to the bundled version.")
        }
        Toggle(isOn: model.binding(\.helmServerSide, PreferenceChange.helmServerSide)) {
          Text("Use server-side apply for Helm chart operations")
          Text(
            "When enabled, Helm will use server-side apply (--server-side=true) for install and upgrade operations. This is always enabled when \"Force conflicts\" is checked."
          )
        }
      }

      KubeconfigSyncsSection(model: model, syncs: model.kubeconfigSyncs)
      HelmChartsSection(helm: model.helm)

      Section("Logs") {
        LabeledContent {
          CombinedLogsPodsField(model: model)
        } label: {
          Text("Pods in a combined logs tab")
          Text(
            "The Logs of a Deployment, DaemonSet, StatefulSet, ReplicaSet or Job read at most this many of its pods, the first ones by name, from \(CombinedLogsPods.minimum) to \(CombinedLogsPods.maximum). Every refresh of the tab, every 10 seconds, asks each of these pods for its lines, at most \(CombinedLogsPods.concurrentRequests) at a time."
          )
        }
      }
    }
  }
}

/// The number of pods of a combined logs tab. A number outside the range is stored clamped, and
/// leaving the field shows what was stored.
private struct CombinedLogsPodsField: View {
  let model: PreferencesModel
  @State private var text = ""
  @FocusState private var isFocused: Bool

  var body: some View {
    HStack {
      TextField("Pods in a combined logs tab", text: $text)
        .labelsHidden()
        .frame(maxWidth: 80)
        .focused($isFocused)
        .onChange(of: text) { _, value in
          let trimmed = value.trimmingCharacters(in: .whitespaces)
          if !trimmed.isEmpty, let number = Double(trimmed), number.isFinite {
            model.change(.maxCombinedLogsPods(CombinedLogsPods.clamp(number)))
          }
        }
        .onChange(of: isFocused) { _, focused in
          if !focused { text = String(model.preferences.maxCombinedLogsPods) }
        }
        .onAppear { text = String(model.preferences.maxCombinedLogsPods) }
      Stepper(
        "Pods in a combined logs tab",
        value: Binding(
          get: { model.preferences.maxCombinedLogsPods },
          set: { value in
            model.change(.maxCombinedLogsPods(value))
            text = String(value)
          }),
        in: CombinedLogsPods.minimum...CombinedLogsPods.maximum
      )
      .labelsHidden()
    }
  }
}

/// A field for a path that saves when the user leaves it, and says when nothing is at the path.
struct PathField: View {
  let label: String
  let prompt: String
  let value: String
  let model: PreferencesModel
  let commit: (String) -> Void

  @State private var draft = ""
  @State private var missing = false
  @FocusState private var isFocused: Bool

  var body: some View {
    VStack(alignment: .leading, spacing: 4) {
      TextField(label, text: $draft, prompt: Text(prompt))
        .labelsHidden()
        // A bezel shows where the empty field is, in the trailing column of the row.
        .textFieldStyle(.roundedBorder)
        .focused($isFocused)
        .onSubmit { commit(draft) }
        .onChange(of: isFocused) { _, focused in
          if !focused, draft != value { commit(draft) }
        }
        .onChange(of: value, initial: true) { _, newValue in
          if !isFocused { draft = newValue }
        }
        .task(id: draft) {
          guard !draft.isEmpty else {
            missing = false
            return
          }
          try? await Task.sleep(for: .milliseconds(100))
          guard !Task.isCancelled else { return }
          missing = await model.pathExists(draft) == false
        }
      if missing, !draft.isEmpty {
        Text("\"\(draft)\" is not a valid file path")
          .font(.callout)
          .foregroundStyle(StatusTone.error.text)
      }
    }
    // A field in the trailing column of a form row has no width of its own.
    .frame(minWidth: 280, idealWidth: 360)
  }
}

/// The synced kubeconfig files and folders.
private struct KubeconfigSyncsSection: View {
  let model: PreferencesModel
  let syncs: KubeconfigSyncsModel

  var body: some View {
    Section {
      if let entries = syncs.entries {
        if entries.isEmpty {
          Text("No files and folders have been synced yet")
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity)
        } else {
          ForEach(entries) { entry in
            HStack {
              Label(entry.filePath, systemImage: Self.symbol(entry.kind))
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
              Button {
                syncs.remove(entry.filePath)
              } label: {
                Label("Remove", systemImage: "minus.circle")
                  .labelStyle(.iconOnly)
              }
              .buttonStyle(.borderless)
              .help("Remove")
              .accessibilityLabel("Remove \(entry.filePath)")
            }
            .accessibilityElement(children: .contain)
            .accessibilityValue(Self.kindName(entry.kind))
          }
        }
      } else {
        ProgressView().controlSize(.small).frame(maxWidth: .infinity)
      }
    } header: {
      HStack {
        Text("Kubeconfig Syncs")
        Spacer()
        Button("Sync…") { pick() }
          .disabled(syncs.entries == nil)
      }
    }
    .task { await syncs.load() }
  }

  private func pick() {
    let panel = NSOpenPanel()
    panel.message = "Sync Files and Folders"
    panel.prompt = "Sync"
    panel.canChooseFiles = true
    panel.canChooseDirectories = true
    panel.allowsMultipleSelection = true
    panel.showsHiddenFiles = true
    panel.directoryURL = model.defaults.kubeconfigSyncPaths.first.map { URL(filePath: $0) }
    guard panel.runModal() == .OK else { return }
    let paths = panel.urls.map { ($0.path(percentEncoded: false) as NSString).standardizingPath }
    Task { await syncs.add(paths) }
  }

  static func symbol(_ kind: KubeconfigSyncKind) -> String {
    switch kind {
    case .file: "doc"
    case .folder: "folder"
    case .unknown: "questionmark.circle"
    }
  }

  static func kindName(_ kind: KubeconfigSyncKind) -> String {
    switch kind {
    case .file: "File"
    case .folder: "Folder"
    case .unknown: "Unknown"
    }
  }
}
