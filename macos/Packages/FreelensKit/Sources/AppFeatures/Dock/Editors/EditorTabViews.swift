/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import DesignSystem
import KubeKit
import SidecarClient
import SwiftUI

/// The bar over an editor (`InfoPanel`): the controls of the tab, the error, Cancel and the buttons
/// that submit.
struct EditorBar<Controls: View>: View {
  var error: String?
  var submitLabel: String
  var busyLabel: String
  var isBusy: Bool
  var canSubmit: Bool
  var cancel: () -> Void
  var submit: (_ andClose: Bool) -> Void
  @ViewBuilder var controls: Controls

  var body: some View {
    HStack(spacing: 10) {
      controls
      Spacer(minLength: 0)
      if isBusy {
        ProgressView().controlSize(.small)
        Text(busyLabel).foregroundStyle(.secondary)
      } else if let error {
        Label(error, systemImage: "exclamationmark.triangle.fill")
          .foregroundStyle(StatusTone.error.text)
          .lineLimit(1)
          .truncationMode(.middle)
          .help(error)
          .textSelection(.enabled)
      }
      Button("Cancel", action: cancel)
      Button(submitLabel) { submit(false) }
        .disabled(!canSubmit)
      Button("\(submitLabel) & Close") { submit(true) }
        .buttonStyle(.borderedProminent)
        .disabled(!canSubmit)
    }
    .controlSize(.small)
    .padding(.horizontal, 10)
    .padding(.vertical, 6)
  }
}

/// The tab of "Create resource": the templates, and the YAML to create.
struct CreateResourceView: View {
  let tab: DockTab
  let context: DockContext
  let sessions: EditorSessions
  @State private var model: CreateResourceModel?
  @State private var userTemplates: [TemplateGroup] = []

  var body: some View {
    Group {
      if let model { content(model) } else { ProgressView().controlSize(.small) }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .task { await load() }
    .task(id: context.resources?.messaging != nil) {
      guard let messaging = context.resources?.messaging else { return }
      await TemplateGroup.follow(messaging) { userTemplates = $0 }
    }
  }

  private func load() async {
    if let found = sessions.creates[tab.id] {
      model = found
      return
    }
    let data = DockTabData.of("create_resource", context: context)
    let created = CreateResourceModel(resources: sessions.resources(context))
    created.onText = { data.set(tab.id, .string($0)) }
    sessions.creates[tab.id] = created
    model = created
    if case .string(let text)?? = await data.entry(tab.id) { created.restore(text) }
  }

  private func content(_ model: CreateResourceModel) -> some View {
    VStack(spacing: 0) {
      EditorBar(
        error: model.error, submitLabel: "Create", busyLabel: "Creating...", isBusy: model.isCreating,
        canSubmit: model.canCreate, cancel: { context.dock.closeTab(tab.id) },
        submit: { andClose in Task { await create(model, andClose: andClose) } }
      ) {
        Menu("Select Template ...") {
          ForEach(userTemplates + [TemplateGroup.builtIn]) { group in
            Section(group.label) {
              ForEach(group.options) { template in
                Button(template.label) { model.edit(template.value) }
              }
            }
          }
        }
        .fixedSize()
      }
      Divider()
      YAMLEditor(
        text: model.text, settings: EditorSessions.settings(context.resources), errorLine: model.errorLine,
        surface: sessions.surface(tab.id), onChange: model.edit)
    }
  }

  private func create(_ model: CreateResourceModel, andClose: Bool) async {
    let notifications = context.resources?.notifications
    let done = await model.create(
      created: { result in
        notifications?.showSuccess(
          "\(result.kind) \(result.name) successfully created.",
          actions: [NotificationAction("Show \(result.name)") { showDetails(result) }])
      },
      failed: { Self.showFailure($0, in: notifications) })
    if done && andClose { context.dock.closeTab(tab.id) }
  }

  /// `showCheckedErrorNotification`: the error itself, and this text only for one without words.
  static func showFailure(_ message: String, in notifications: NotificationStore?) {
    notifications?.showError(message.isEmpty ? "Unknown error occurred while creating resources" : message)
  }

  private func showDetails(_ result: CreateResourceModel.Created) {
    guard let resources = context.resources, let session = context.session,
      let frame = context.center.frame
    else { return }
    let link = ResourceLink.lookup(
      kind: result.kind, apiVersion: result.apiVersion, name: result.name, namespace: result.namespace,
      parentNamespace: nil,
      resources: resources.knownResources(in: session, known: frame.state(of: context.clusterId).knownResources))
    if let link { session.detailsLink = link.path }
  }
}

/// The tab that edits an object.
struct EditResourceView: View {
  let tab: DockTab
  let context: DockContext
  let sessions: EditorSessions
  @State private var model: EditResourceModel?
  @State private var isMissing = false

  var body: some View {
    Group {
      if let model {
        content(model)
      } else if isMissing {
        ContentUnavailableView("Resource not found", systemImage: "questionmark.circle")
      } else {
        ProgressView().controlSize(.small)
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    // Again once the cluster is connected, for a tab that shows before it.
    .task(id: context.session != nil) { await load() }
  }

  private func load() async {
    if model == nil { model = sessions.edits[tab.id] }
    if model == nil {
      let data = DockTabData.of("edit_resource_store", context: context)
      guard let entry = await data.entry(tab.id) else { return }
      guard let selfLink = entry?["resource"]?.stringValue else {
        isMissing = true
        return
      }
      let created =
        sessions.edits[tab.id]
        ?? EditResourceModel(
          selfLink: selfLink, draft: entry?["draft"]?.stringValue, resources: sessions.resources(context))
      created.onDraft = { [weak created] draft in
        guard let created else { return }
        var value: [String: JSONValue] = ["resource": .string(created.selfLink)]
        if let draft { value["draft"] = .string(draft) }
        data.set(tab.id, .object(value))
      }
      sessions.edits[tab.id] = created
      model = created
    }
    if context.session != nil { await model?.load() }
  }

  @ViewBuilder
  private func content(_ model: EditResourceModel) -> some View {
    switch model.state {
    case .loading:
      ProgressView().controlSize(.small).accessibilityLabel("Loading resource")
    case .failed(let message):
      ContentUnavailableView {
        Label("Resource not found", systemImage: "questionmark.circle")
      } description: {
        Text(message)
      } actions: {
        Button("Try again") { Task { await model.load() } }
      }
    case .loaded:
      VStack(spacing: 0) {
        EditorBar(
          error: model.error, submitLabel: "Save", busyLabel: "Applying...", isBusy: model.isSaving,
          canSubmit: model.canSave, cancel: { context.dock.closeTab(tab.id) },
          submit: { andClose in Task { await save(model, andClose: andClose) } }
        ) {
          LabeledContent("Kind") { Badge(model.kind, isExpandable: false) }
          LabeledContent("Name") { Badge(model.name, isExpandable: false) }
          LabeledContent("Namespace") { Badge(model.namespace, isExpandable: false) }
          Toggle("Sort", isOn: Binding { model.sortKeys } set: { model.setSortKeys($0) })
          Toggle(
            "Managed Fields",
            isOn: Binding { model.showsManagedFields } set: { model.setShowsManagedFields($0) })
        }
        Divider()
        YAMLEditor(
          text: model.text, settings: EditorSessions.settings(context.resources), errorLine: model.errorLine,
          surface: sessions.surface(tab.id), onChange: model.edit)
      }
    }
  }

  private func save(_ model: EditResourceModel, andClose: Bool) async {
    let notifications = context.resources?.notifications
    do {
      let saved = try await model.save()
      notifications?.showSuccess("\(saved.kind) \(saved.name) updated.")
      if andClose { context.dock.closeTab(tab.id) }
    } catch {
      notifications?.showError("Failed to save resource: \(EditorFailure.describe(error))")
    }
  }
}
