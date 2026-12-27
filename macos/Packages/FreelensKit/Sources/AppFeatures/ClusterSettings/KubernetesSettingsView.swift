/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import SwiftUI

/// The Kubernetes page: the kubectl and helm this cluster runs in place of the global ones.
struct KubernetesSettingsView: View {
  let context: EntitySettingContext

  private var preferences: ClusterPreferences {
    context.store.model.preferences(of: context.entity.uid) ?? ClusterPreferences()
  }

  var body: some View {
    Form {
      SettingSection(
        title: "Path to kubectl binary",
        hint:
          "The kubectl to run for this cluster, in place of the \"Path to kubectl binary\" preference and the kubectl matched to the cluster's version, which is then not downloaded. Leave it empty to use the global preferences. Reopen the terminals of this cluster after changing it."
      ) {
        BinaryPathField(context: context, binary: .kubectl, saved: preferences.kubectlPath ?? "")
      }
      SettingSection(
        title: "Path to helm binary",
        hint:
          "The helm to run for this cluster, in place of the \"Path to helm binary\" preference. Leave it empty to use the global preference."
      ) {
        BinaryPathField(context: context, binary: .helm, saved: preferences.helmPath ?? "")
      }
    }
    .settingsForm()
  }
}

/// A path field with Clear and Pick buttons, and the error of a path that does not exist.
struct BinaryPathField: View {
  let context: EntitySettingContext
  let binary: ClusterBinary
  let saved: String

  @State private var path: String
  @State private var error: String?
  @FocusState private var isFocused: Bool

  init(context: EntitySettingContext, binary: ClusterBinary, saved: String) {
    self.context = context
    self.binary = binary
    self.saved = saved
    _path = State(initialValue: saved)
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 4) {
      HStack {
        TextField(
          "Path to \(binary.name) binary", text: $path, prompt: Text("From the global preferences")
        )
        .labelsHidden()
        .focused($isFocused)
        .onSubmit(commit)
        .onChange(of: isFocused) { _, focused in
          if !focused { commit() }
        }
        .onChange(of: saved) { _, value in path = value }
        .accessibilityIdentifier("cluster-\(binary.name)-path")
        if !path.isEmpty {
          Button("Clear", systemImage: "xmark.circle.fill") { set("") }
            .labelStyle(.iconOnly)
            .buttonStyle(.borderless)
            .help("Clear")
        }
        Button("Pick from filesystem", systemImage: "folder") {
          Task {
            let request = PathPickRequest(message: "Choose the \(binary.name) binary", choosesDirectory: false)
            if let picked = await context.actions.environment.pickPath(request) { set(picked) }
          }
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.borderless)
        .help("Pick from filesystem")
      }
      if let error { SettingError(text: error) }
    }
    // The check waits 100 ms after the last key, as the Electron validator does.
    .task(id: path) {
      try? await Task.sleep(for: .milliseconds(100))
      guard !Task.isCancelled else { return }
      error = await context.actions.binaryPathError(path)
    }
  }

  private func commit() {
    path = context.actions.commitBinaryPath(path, binary: binary, of: context.entity.uid)
  }

  private func set(_ value: String) {
    path = value
    commit()
  }
}
