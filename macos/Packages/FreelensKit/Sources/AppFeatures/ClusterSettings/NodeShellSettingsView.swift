/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import SwiftUI

/// The Node Shell and Debug page. The values are saved when a field loses focus and when the page
/// closes, which is when the Electron page saves them.
struct NodeShellSettingsView: View {
  let context: EntitySettingContext

  @State private var values: NodeShellValues
  @FocusState private var focused: Field?

  private enum Field: Hashable { case linux, windows, secret, debug }

  init(context: EntitySettingContext) {
    self.context = context
    _values = State(
      initialValue: NodeShellValues(saved: context.store.model.preferences(of: context.entity.uid) ?? .init()))
  }

  var body: some View {
    Form {
      SettingSection(
        title: "Node shell image for Linux",
        hint: "Node shell image. Used for creating node shell pod on Linux nodes."
      ) {
        field(
          "Node shell image for Linux", $values.nodeShellImage, .linux, prompt: "Default image: \(initialNodeShellImage)")
      }
      SettingSection(
        title: "Node shell image for Windows",
        hint: "Node shell image. Used for creating node shell pod on Windows nodes."
      ) {
        field(
          "Node shell image for Windows", $values.nodeShellWindowsImage, .windows,
          prompt: "Default image: \(initialNodeShellWindowsImage)")
      }
      SettingSection(
        title: "Image pull secret",
        hint:
          "Name of a pre-existing secret in the kube-system namespace. An optional setting. Used for pulling image from a private registry."
      ) {
        field("Image pull secret", $values.imagePullSecret, .secret, prompt: "Specify a secret name...", clear: "Clear")
      }
      SettingSection(
        title: "Debug container image",
        hint:
          "Image that the dialog for debugging a pod suggests for its ephemeral container. It can be changed there."
      ) {
        field(
          "Debug container image", $values.debugContainerImage, .debug,
          prompt: "Default image: \(initialDebugContainerImage)")
      }
    }
    .settingsForm()
    .onChange(of: focused) { old, _ in
      if old != nil { save() }
    }
    .onDisappear(perform: save)
  }

  private func field(
    _ title: String, _ text: Binding<String>, _ field: Field, prompt: String, clear: String = "Reset"
  ) -> some View {
    HStack {
      TextField(title, text: text, prompt: Text(prompt))
        .labelsHidden()
        .focused($focused, equals: field)
        .onSubmit(save)
      if !text.wrappedValue.isEmpty {
        Button(clear, systemImage: "xmark.circle.fill") {
          text.wrappedValue = ""
          save()
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.borderless)
        .help(clear)
      }
    }
  }

  private func save() {
    context.actions.saveNodeShell(values, of: context.entity.uid)
  }
}
