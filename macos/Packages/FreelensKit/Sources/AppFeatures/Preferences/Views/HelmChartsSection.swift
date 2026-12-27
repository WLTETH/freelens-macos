/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import AppKit
import SwiftUI

/// The Helm repositories: a menu of the public repositories that adds or removes one, a button
/// for a custom repository, and the active repositories.
struct HelmChartsSection: View {
  let helm: HelmRepositoriesModel
  @State private var addsCustomRepository = false

  var body: some View {
    Section {
      if let error = helm.errorMessage {
        Text(error)
          .foregroundStyle(.secondary)
          .frame(maxWidth: .infinity)
      } else if helm.isLoadingActive && helm.active.isEmpty {
        ProgressView().controlSize(.small).frame(maxWidth: .infinity)
      } else {
        ForEach(helm.active) { repository in
          HStack {
            VStack(alignment: .leading, spacing: 2) {
              Text(repository.name)
              Text(repository.url)
                .font(.callout)
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button {
              Task { await helm.remove(repository) }
            } label: {
              Label("Remove", systemImage: "minus.circle")
                .labelStyle(.iconOnly)
            }
            .buttonStyle(.borderless)
            .help("Remove")
            .accessibilityLabel("Remove \(repository.name)")
          }
          .accessibilityElement(children: .contain)
        }
      }
    } header: {
      HStack {
        Text("Helm Charts")
        Spacer()
        if helm.errorMessage == nil {
          publicRepositoriesMenu
          Button("Add Custom Helm Repo") { addsCustomRepository = true }
        }
      }
    }
    .task { await helm.load() }
    .sheet(isPresented: $addsCustomRepository) {
      AddHelmRepositorySheet(helm: helm)
    }
  }

  private var publicRepositoriesMenu: some View {
    Menu("Repositories") {
      ForEach(helm.publicRepositories) { repository in
        Toggle(
          repository.name,
          isOn: Binding(get: { helm.isActive(repository) }, set: { _ in Task { await helm.toggle(repository) } }))
      }
    }
    .fixedSize()
    .disabled(helm.isLoadingPublic || helm.isLoadingActive)
  }
}

/// The dialog that adds a custom Helm repository.
private struct AddHelmRepositorySheet: View {
  let helm: HelmRepositoriesModel
  @Environment(\.dismiss) private var dismiss
  @State private var repository = HelmRepository()
  @State private var showsMore = false
  @State private var isAdding = false

  private static let keyExtensions = ["key", "keystore", "jks", "p12", "pfx", "pem"]
  private static let certExtensions = ["crt", "cer", "ca-bundle", "p7b", "p7c", "p7s", "p12", "pfx", "pem"]
  private static let systemName = /^[a-z0-9]([-a-z0-9]*[a-z0-9])?(\.[a-z0-9]([-a-z0-9]*[a-z0-9])?)*$/

  private var nameIsValid: Bool {
    repository.name.trimmingCharacters(in: .whitespaces).wholeMatch(of: Self.systemName) != nil
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      Text("Add custom Helm Repo").font(.headline)
      Form {
        TextField("Name", text: $repository.name, prompt: Text("Helm repo name"))
        if !repository.name.isEmpty, !nameIsValid {
          Text(
            "A System Name must be lowercase DNS labels separated by dots. DNS labels are alphanumerics and dashes enclosed by alphanumerics."
          )
          .font(.callout)
          .foregroundStyle(.secondary)
        }
        TextField("URL", text: $repository.url, prompt: Text("URL"))
        DisclosureGroup("More", isExpanded: $showsMore) {
          Section("Security settings") {
            Toggle("Skip TLS certificate checks for the repository", isOn: $repository.insecureSkipTlsVerify)
            FileField(label: "Key file", path: $repository.keyFile, extensions: Self.keyExtensions)
            FileField(label: "Ca file", path: $repository.caFile, extensions: Self.certExtensions)
            FileField(label: "Certificate file", path: $repository.certFile, extensions: Self.certExtensions)
          }
          Section("Chart Repository Credentials") {
            TextField("Username", text: $repository.username)
            SecureField("Password", text: $repository.password)
          }
        }
      }
      .formStyle(.grouped)
      HStack {
        Spacer()
        Button("Cancel", role: .cancel) { dismiss() }
          .keyboardShortcut(.cancelAction)
        Button {
          Task {
            isAdding = true
            var submitted = repository
            submitted.name = submitted.name.trimmingCharacters(in: .whitespaces)
            await helm.add(submitted)
            isAdding = false
            dismiss()
          }
        } label: {
          ZStack {
            Text("Add").opacity(isAdding ? 0 : 1)
            if isAdding { ProgressView().controlSize(.small) }
          }
        }
        .keyboardShortcut(.defaultAction)
        .buttonStyle(.borderedProminent)
        .disabled(isAdding || !nameIsValid || repository.url.isEmpty)
        .accessibilityLabel("Add")
      }
    }
    .padding(20)
    .frame(minWidth: 460, idealWidth: 520)
  }
}

/// A field for the path of a file, with a button that picks one of the given types.
private struct FileField: View {
  let label: String
  @Binding var path: String
  let extensions: [String]

  var body: some View {
    LabeledContent(label) {
      HStack {
        TextField(label, text: $path, prompt: Text(label))
          .labelsHidden()
        Button("Choose…") { choose() }
      }
    }
  }

  private func choose() {
    let panel = NSOpenPanel()
    panel.canChooseFiles = true
    panel.canChooseDirectories = false
    panel.allowsMultipleSelection = false
    panel.message = label
    panel.allowedContentTypes = []
    panel.allowsOtherFileTypes = true
    // The panel holds its delegate weakly; the filter lives until the modal panel closes.
    let filter = ExtensionFilter(extensions: extensions)
    panel.delegate = filter
    let response = panel.runModal()
    withExtendedLifetime(filter) {}
    if response == .OK, let url = panel.url {
      path = url.path(percentEncoded: false)
    }
  }
}

/// Lets the open panel select only files with the given extensions, including ones that have no
/// system type, such as `ca-bundle`.
private final class ExtensionFilter: NSObject, NSOpenSavePanelDelegate {
  let extensions: Set<String>

  init(extensions: [String]) {
    self.extensions = Set(extensions)
  }

  func panel(_ sender: Any, shouldEnable url: URL) -> Bool {
    url.hasDirectoryPath || extensions.contains(url.pathExtension.lowercased())
  }
}
