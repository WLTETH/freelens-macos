/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import DesignSystem
import Foundation
import KubeKit
import Observation
import SwiftUI

/// The fields of the dialogs that create a role, a cluster role or a service account: a name, and a
/// namespace for the kinds that have one.
@MainActor
@Observable
final class AccessCreateModel {
  var name = ""
  var namespace = "default"
  private(set) var isCreating = false

  /// The name needs a character other than a space (`required`).
  var hasName: Bool { !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

  func reset() {
    name = ""
    namespace = "default"
  }

  /// Creates the object with an empty body, as `store.create(params)` does, and shows its details. Returns
  /// whether the dialog can close; a failure shows as a notification.
  func create<T: KubeModel>(
    _ type: T.Type, namespaced: Bool, fallback: String, context: ResourceContext,
    afterCreate: ((T) async throws -> T)? = nil
  ) async -> Bool {
    isCreating = true
    defer { isCreating = false }
    do {
      var created = try await context.session.client.create(
        type, resource: T.resource, name: name, namespace: namespaced ? namespace : nil, body: Data("{}".utf8))
      if let afterCreate { created = try await afterCreate(created) }
      context.showDetails(created.selfLink ?? T.resource.selfLink(name: name, namespace: namespaced ? namespace : nil))
      return true
    } catch {
      let message = ResourceErrors.message(error)
      context.resources.notifications?.showError(message.isEmpty ? fallback : message)
      return false
    }
  }
}

/// A dialog with a title, a form and Cancel and Create buttons.
struct AccessDialogFrame<Content: View>: View {
  let title: String
  let actionTitle: String
  let canSubmit: Bool
  let isWorking: Bool
  let submit: () async -> Void
  let close: @MainActor () -> Void
  @ViewBuilder let content: Content

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      Text(title)
        .font(.title3.weight(.semibold))
        .padding([.top, .horizontal], 20)
        .padding(.bottom, 8)
      Form { content }
        .formStyle(.grouped)
      HStack {
        Spacer()
        Button("Cancel", role: .cancel) { close() }
          .keyboardShortcut(.cancelAction)
        Button {
          Task { await submit() }
        } label: {
          if isWorking { ProgressView().controlSize(.small) } else { Text(actionTitle) }
        }
        .keyboardShortcut(.defaultAction)
        .disabled(!canSubmit || isWorking)
      }
      .padding(20)
    }
    .frame(minWidth: 480)
  }
}

/// The names of the namespaces of the cluster for a picker, the chosen one included.
@MainActor
func accessNamespaceNames(_ context: ResourceContext, including chosen: String) -> [String] {
  let names = context.session.allNamespaceNames
  return names.contains(chosen) ? names : [chosen] + names
}

/// The dialog that creates a namespaced object that has only a name: a role or a service account.
struct AccessNamedObjectDialog: View {
  let title: String
  let nameLabel: String
  let namePrompt: String
  /// Checks the name as the Electron input does, and gives the message it shows when it is wrong.
  var validate: ((String) -> String?)?
  let isNamespaced: Bool
  let create: (AccessCreateModel) async -> Bool
  let context: ResourceContext
  let close: @MainActor () -> Void
  @State private var model = AccessCreateModel()

  var body: some View {
    let problem = validate.flatMap { check in model.name.isEmpty ? nil : check(model.name) }
    AccessDialogFrame(
      title: title, actionTitle: "Create", canSubmit: model.hasName && problem == nil, isWorking: model.isCreating,
      submit: { if await create(model) { close() } }, close: close
    ) {
      TextField(nameLabel, text: $model.name, prompt: Text(namePrompt))
      if let problem {
        Text(problem)
          .font(.caption)
          .foregroundStyle(StatusTone.error.text)
      }
      if isNamespaced {
        Picker("Namespace", selection: $model.namespace) {
          ForEach(accessNamespaceNames(context, including: model.namespace), id: \.self) { Text($0).tag($0) }
        }
      }
    }
    .onAppear { model.reset() }
  }
}
