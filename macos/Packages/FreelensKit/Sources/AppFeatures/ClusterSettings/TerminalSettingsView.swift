/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import SwiftUI

/// The Terminal page: the directory the terminal starts in, and the default namespace of kubectl.
struct TerminalSettingsView: View {
  let context: EntitySettingContext

  @State private var directory: String
  @State private var placeholderNamespace = "default"
  @FocusState private var directoryFocused: Bool

  init(context: EntitySettingContext) {
    self.context = context
    _directory = State(initialValue: context.store.model.preferences(of: context.entity.uid)?.terminalCWD ?? "")
  }

  private var id: String { context.entity.uid }

  var body: some View {
    Form {
      SettingSection(
        title: "Working Directory",
        hint:
          "An explicit start path where the terminal will be launched, this is used as the current working directory (cwd) for the shell process."
      ) {
        HStack {
          TextField("Working Directory", text: $directory, prompt: Text("$HOME"))
            .labelsHidden()
            .focused($directoryFocused)
            .onSubmit { commitDirectory() }
            .onChange(of: directoryFocused) { _, focused in
              if !focused { commitDirectory() }
            }
            .accessibilityIdentifier("working-directory")
          if !directory.isEmpty {
            Button("Clear", systemImage: "xmark.circle.fill") { setAndCommit("") }
              .labelStyle(.iconOnly)
              .buttonStyle(.borderless)
              .help("Clear")
          }
          Button("Pick from filesystem", systemImage: "folder") {
            Task {
              let request = PathPickRequest(message: "Choose Working Directory", choosesDirectory: true)
              if let picked = await context.actions.environment.pickPath(request) { setAndCommit(picked) }
            }
          }
          .labelStyle(.iconOnly)
          .buttonStyle(.borderless)
          .help("Pick from filesystem")
        }
      }
      SettingSection(title: "Default Namespace", hint: "Default namespace used for kubectl.") {
        CommitTextField(
          "Default Namespace", saved: context.store.model.preferences(of: id)?.defaultNamespace ?? "",
          prompt: placeholderNamespace, accessibilityIdentifier: "default-namespace"
        ) { context.actions.saveDefaultNamespace($0, of: id) }
      }
    }
    .settingsForm()
    .task(id: context.store.model.contextName(of: id)) {
      guard let contextName = context.store.model.contextName(of: id) else { return }
      let namespace = await context.actions.environment.contextNamespace(id, contextName)
      placeholderNamespace = namespace.flatMap { $0.isEmpty ? nil : $0 } ?? "default"
    }
  }

  private func commitDirectory() {
    let typed = directory
    Task {
      if case .saved(let resolved) = await context.actions.commitWorkingDirectory(typed, of: id) {
        directory = resolved
      }
    }
  }

  private func setAndCommit(_ path: String) {
    directory = path
    commitDirectory()
  }
}
