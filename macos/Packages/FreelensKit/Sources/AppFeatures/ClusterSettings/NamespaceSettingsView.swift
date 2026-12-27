/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import SwiftUI

/// The Namespace page: the namespaces the user can see when the cluster does not list them, and
/// the authorization check.
struct NamespaceSettingsView: View {
  let context: EntitySettingContext

  @State private var newNamespaces = ""
  @State private var showsError = false

  private var id: String { context.entity.uid }

  var body: some View {
    let namespaces = context.store.model.accessibleNamespaces(of: id)
    let isValid = newNamespaces.isEmpty || SettingRules.isSystemNames(newNamespaces)

    Form {
      SettingSection(
        title: "Accessible Namespaces",
        hint:
          "This setting is useful for manually specifying which namespaces you have access to. This is useful when you do not have permissions to list namespaces."
      ) {
        VStack(alignment: .leading, spacing: 4) {
          TextField(
            "Accessible Namespaces", text: $newNamespaces, prompt: Text("Add new namespaces (comma-separated)...")
          )
          .labelsHidden()
          .onSubmit {
            if isValid {
              context.actions.addAccessibleNamespaces(newNamespaces, of: id)
              newNamespaces = ""
              showsError = false
            } else {
              showsError = true
            }
          }
          .onChange(of: newNamespaces) { _, _ in showsError = false }
          .accessibilityIdentifier("accessible-namespaces")
          if showsError { SettingError(text: SettingRules.systemNamesMessage) }
        }
        ForEach(namespaces, id: \.self) { name in
          HStack {
            Text(name).textSelection(.enabled)
            Spacer()
            Button("Remove \(name)", systemImage: "trash") {
              context.actions.removeAccessibleNamespace(name, of: id)
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.borderless)
            .help("Remove")
          }
        }
      }
      SettingSection(
        title: "Performance",
        hint:
          "Skip the per-namespace authorization check when connecting to this cluster. Speeds up connection but may show resources you cannot access."
      ) {
        Toggle(
          "Skip namespace authorization check",
          isOn: Binding(
            get: { context.store.model.preferences(of: id)?.skipNamespaceAuthorizationCheck ?? false },
            set: { context.actions.setSkipNamespaceAuthorizationCheck($0, of: id) }))
      }
    }
    .settingsForm()
  }
}
