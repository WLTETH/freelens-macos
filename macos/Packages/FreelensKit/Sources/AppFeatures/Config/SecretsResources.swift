/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import DesignSystem
import Foundation
import KubeKit
import Observation
import SidecarClient
import SwiftUI

/// The secrets of a cluster: the list at `/secrets` (`Secrets`), the details of a secret
/// (`SecretDetails`), which reveal and edit its values, and the dialog that creates one
/// (`AddSecretDialog`).
@MainActor
enum SecretsResources {
  static let path = "/secrets"

  static var registrations: [ClusterResourceRegistration] {
    [.list(path, list)]
  }

  enum Column {
    static let name = "name"
    static let namespace = "namespace"
    static let labels = "labels"
    static let keys = "keys"
    static let type = "type"
    static let age = "age"
  }

  static var kind: ResourceKind<Secret> {
    ResourceKind(
      Secret.self, details: { secret, context in AnyView(SecretDetailsSection(secret: secret, context: context)) })
  }

  static var list: ResourceList<Secret> {
    ResourceList(
      kind: kind, title: "Secrets", tableId: "configuration_secrets",
      add: ResourceAdd(help: "Create new Secret") { context, close in
        AnyView(AddSecretDialog(model: AddSecretModel(), context: context, close: close))
      },
      searchFilters: [{ $0.searchFields }, { $0.keys }], isConfigurable: true, columns: columns)
  }

  static func columns(_ context: ResourceContext) -> [ResourceColumn<Secret>] {
    [
      .text(id: Column.name, title: "Name", minWidth: 120, idealWidth: 240) { $0.name },
      ResourceColumn(
        id: Column.namespace, title: "Namespace", minWidth: 80, idealWidth: 140, sortKey: { .text($0.namespace ?? "") }
      ) { ResourceCells.namespaceBadge($0.namespace ?? "", context: context) },
      ResourceColumn(
        id: Column.keys, title: "Keys", minWidth: 120, idealWidth: 240, sortKey: { .list($0.keys.map { .text($0) }) }
      ) { ResourceCells.text($0.keys.joined(separator: ", ")) },
      ResourceColumn(
        id: Column.type, title: "Type", minWidth: 120, idealWidth: 200, sortKey: { .optional($0.type) }
      ) { ResourceCells.text($0.type ?? "") },
      .age(id: Column.age),
    ]
  }
}

// MARK: Details

/// The values of a secret that the user reveals and edits. The values are base64 as the cluster
/// has them. A hidden value shows and edits as that text; a revealed value shows and edits as the
/// decoded text, which is encoded again as it changes.
@MainActor
@Observable
final class SecretDataModel {
  private(set) var keys: [String] = []
  private(set) var values: [String: String] = [:]
  private(set) var revealed: Set<String> = []
  private(set) var isSaving = false
  @ObservationIgnored private var shown: [String: String]?

  init(data: [String: String]?) {
    showData(data)
  }

  /// Shows the newest data, every value hidden again, when it changed since it was last shown.
  func update(data: [String: String]?) {
    if data != shown { showData(data) }
  }

  private func showData(_ data: [String: String]?) {
    shown = data
    keys = JSKeyOrder.keys(data ?? [:])
    values = data ?? [:]
    revealed = []
  }

  /// The decoded text of a value, `nil` when it is empty or is not base64 of UTF-8 text.
  func decoded(_ key: String) -> String? {
    guard let value = values[key], !value.isEmpty else { return nil }
    return ConfigBase64.decode(value)
  }

  /// A value that cannot be decoded has no Show button until it is saved.
  func canToggle(_ key: String) -> Bool { decoded(key) != nil }

  func isRevealed(_ key: String) -> Bool { revealed.contains(key) && canToggle(key) }

  func toggle(_ key: String) {
    if revealed.contains(key) { revealed.remove(key) } else { revealed.insert(key) }
  }

  /// The text in the field of a value.
  func displayValue(_ key: String) -> String {
    if isRevealed(key), let decoded = decoded(key) { return decoded }
    return values[key] ?? ""
  }

  /// `editData`: what the user types is the base64 text while the value is hidden, else the text.
  func edit(_ key: String, to text: String) {
    values[key] = isRevealed(key) ? ConfigBase64.encode(text) : text
  }

  /// `getValueToCopy`: the decoded value, shown or not, or the value as stored when it cannot be decoded.
  func valueToCopy(_ key: String) -> String {
    let value = values[key] ?? ""
    return ConfigBase64.decode(value) ?? value
  }

  /// `saveSecret`.
  func save(_ secret: Secret, client: KubeClient, notifications: NotificationStore?) async {
    isSaving = true
    defer { isSaving = false }
    do {
      var updated = secret
      updated.data = Dictionary(uniqueKeysWithValues: keys.map { ($0, values[$0] ?? "") })
      _ = try await client.update(
        Secret.self, resource: Secret.resource, name: secret.name, namespace: secret.namespace,
        body: try JSONEncoder().encode(updated))
      notifications?.showSuccess("Secret successfully updated.")
    } catch {
      let message = ResourceErrors.message(error)
      notifications?.showError(message.isEmpty ? "Unknown error occurred while updating the secret" : message)
    }
  }
}

/// The type and the values of a secret, its certificates, and the Save button.
struct SecretDetailsSection: View {
  let secret: Secret
  let context: ResourceContext
  @State private var model: SecretDataModel

  init(secret: Secret, context: ResourceContext) {
    self.secret = secret
    self.context = context
    _model = State(initialValue: SecretDataModel(data: secret.data))
  }

  var body: some View {
    Group {
      DetailRow("Type", value: secret.type)
      if !model.keys.isEmpty {
        DetailSectionTitle("Data")
        ForEach(model.keys, id: \.self) { key in
          ConfigValueEditor(
            name: key,
            text: Binding {
              model.displayValue(key)
            } set: {
              model.edit(key, to: $0)
            },
            copyText: model.valueToCopy(key)
          ) {
            if model.canToggle(key) {
              Button {
                model.toggle(key)
              } label: {
                Image(systemName: model.isRevealed(key) ? "eye" : "eye.slash")
              }
              .buttonStyle(.borderless)
              .help(model.isRevealed(key) ? "Hide" : "Show")
              .accessibilityLabel(model.isRevealed(key) ? "Hide \(key)" : "Show \(key)")
            }
          }
        }
        Button {
          Task {
            await model.save(secret, client: context.session.client, notifications: context.resources.notifications)
          }
        } label: {
          if model.isSaving {
            ProgressView().controlSize(.small)
          } else {
            Text("Save")
          }
        }
        .buttonStyle(.borderedProminent)
        .disabled(model.isSaving)
        .padding(.vertical, 8)
      }
      SecretCertificatesView(
        blocks: SecretCertificates.blocks(keys: model.keys, values: model.values),
        messaging: context.resources.messaging)
    }
    .onChange(of: secret.data) { _, data in model.update(data: data) }
  }
}

// MARK: Add dialog

/// The fields of the dialog that creates a secret, as `AddSecretDialog` keeps them.
@MainActor
@Observable
final class AddSecretModel {
  struct Field: Identifiable, Equatable {
    let id = UUID()
    var key = ""
    var value = ""
    var isRequired = false
  }

  struct Template: Equatable {
    var annotations: [Field] = []
    var labels: [Field] = []
    var data: [Field] = []
  }

  enum Section: String, CaseIterable {
    case annotations = "Annotations"
    case labels = "Labels"
    case data = "Data"
  }

  /// The types the dialog offers, with the names it shows (`reverseSecretTypeMap`).
  static let types: [(type: String, label: String)] = [
    (SecretType.opaque, "Opaque"), (SecretType.serviceAccountToken, "ServiceAccountToken"),
  ]

  static func makeTemplates() -> [String: Template] {
    [
      SecretType.opaque: Template(),
      SecretType.serviceAccountToken: Template(annotations: [
        Field(key: "kubernetes.io/service-account.name", isRequired: true),
        Field(key: "kubernetes.io/service-account.uid", isRequired: true),
      ]),
    ]
  }

  var name = ""
  var namespace = "default"
  var type = SecretType.opaque
  private(set) var templates = AddSecretModel.makeTemplates()
  private(set) var isCreating = false

  func reset() {
    name = ""
    templates = Self.makeTemplates()
  }

  func fields(_ section: Section) -> [Field] {
    let template = templates[type] ?? Template()
    return switch section {
    case .annotations: template.annotations
    case .labels: template.labels
    case .data: template.data
    }
  }

  private func mutate(_ section: Section, _ change: (inout [Field]) -> Void) {
    var template = templates[type] ?? Template()
    switch section {
    case .annotations: change(&template.annotations)
    case .labels: change(&template.labels)
    case .data: change(&template.data)
    }
    templates[type] = template
  }

  func addField(_ section: Section) {
    mutate(section) { $0.append(Field()) }
  }

  func removeField(_ section: Section, id: UUID) {
    mutate(section) { fields in fields.removeAll { $0.id == id && !$0.isRequired } }
  }

  func setField(_ section: Section, id: UUID, key: String? = nil, value: String? = nil) {
    mutate(section) { fields in
      guard let index = fields.firstIndex(where: { $0.id == id }) else { return }
      if let key, !fields[index].isRequired { fields[index].key = key }
      if let value { fields[index].value = value }
    }
  }

  /// `systemName`: lowercase DNS labels separated by dots.
  static func isSystemName(_ value: String) -> Bool {
    value.range(
      of: #"^[a-z0-9]([-a-z0-9]*[a-z0-9])?(\.[a-z0-9]([-a-z0-9]*[a-z0-9])?)*$"#, options: .regularExpression) != nil
  }

  static let systemNameMessage =
    "A System Name must be lowercase DNS labels separated by dots. DNS labels are alphanumerics and dashes enclosed by alphanumerics."

  /// The name is valid and every required field has a value.
  var canCreate: Bool {
    let required = Section.allCases.flatMap(fields).filter(\.isRequired)
    return Self.isSystemName(name) && required.allSatisfy { !$0.value.trimmingCharacters(in: .whitespaces).isEmpty }
  }

  /// `getDataFromFields`: the fields that have a value, by key, with the value processed.
  static func entries(_ fields: [Field], process: (String) -> String = { $0 }) -> [String: String] {
    var result: [String: String] = [:]
    for field in fields where !field.value.isEmpty { result[field.key] = process(field.value) }
    return result
  }

  /// The body that creates the secret.
  func body() throws -> Data {
    let template = templates[type] ?? Template()
    let object: JSONValue = [
      "type": .string(type),
      "data": .object(Self.entries(template.data, process: ConfigBase64.encode).mapValues(JSONValue.string)),
      "metadata": [
        "name": .string(name), "namespace": .string(namespace),
        "annotations": .object(Self.entries(template.annotations).mapValues(JSONValue.string)),
        "labels": .object(Self.entries(template.labels).mapValues(JSONValue.string)),
      ],
    ]
    return try object.serialized()
  }

  /// `createSecret`: creates the secret and shows its details; shows the error when it fails.
  /// Returns whether the dialog can close.
  func create(context: ResourceContext) async -> Bool {
    isCreating = true
    defer { isCreating = false }
    do {
      let created = try await context.session.client.create(
        Secret.self, resource: Secret.resource, name: name, namespace: namespace, body: try body())
      context.showDetails(created.selfLink ?? Secret.resource.selfLink(name: name, namespace: namespace))
      return true
    } catch {
      let message = ResourceErrors.message(error)
      context.resources.notifications?.showError(
        message.isEmpty ? "Unknown error occurred while creating a Secret" : message)
      return false
    }
  }
}

struct AddSecretDialog: View {
  @State var model: AddSecretModel
  let context: ResourceContext
  let close: @MainActor () -> Void

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      Text("Create Secret")
        .font(.title3.weight(.semibold))
        .padding([.top, .horizontal], 20)
        .padding(.bottom, 8)
      Form {
        TextField("Secret name", text: $model.name, prompt: Text("Name"))
        if !model.name.isEmpty, !AddSecretModel.isSystemName(model.name) {
          Text(AddSecretModel.systemNameMessage)
            .font(.caption)
            .foregroundStyle(StatusTone.error.text)
        }
        Picker("Namespace", selection: $model.namespace) {
          ForEach(namespaces, id: \.self) { Text($0).tag($0) }
        }
        Picker("Secret type", selection: $model.type) {
          ForEach(AddSecretModel.types, id: \.type) { Text($0.label).tag($0.type) }
        }
        ForEach(AddSecretModel.Section.allCases, id: \.self) { section in
          Section {
            ForEach(model.fields(section)) { field in
              HStack(alignment: .top) {
                TextField(
                  "Name",
                  text: Binding {
                    field.key
                  } set: {
                    model.setField(section, id: field.id, key: $0)
                  }
                )
                .disabled(field.isRequired)
                TextField(
                  "Value",
                  text: Binding {
                    field.value
                  } set: {
                    model.setField(section, id: field.id, value: $0)
                  },
                  axis: .vertical
                )
                .lineLimit(1...5)
                Button {
                  model.removeField(section, id: field.id)
                } label: {
                  Image(systemName: "minus.circle")
                }
                .buttonStyle(.borderless)
                .disabled(field.isRequired)
                .help(field.isRequired ? "Required field" : "Remove field")
                .accessibilityLabel(field.isRequired ? "Required field" : "Remove field")
              }
            }
          } header: {
            HStack {
              Text(section.rawValue)
              Button {
                model.addField(section)
              } label: {
                Image(systemName: "plus.circle")
              }
              .buttonStyle(.borderless)
              .help("Add field")
              .accessibilityLabel("Add \(section.rawValue) field")
            }
          }
        }
      }
      .formStyle(.grouped)
      HStack {
        Spacer()
        Button("Cancel", role: .cancel) { close() }
          .keyboardShortcut(.cancelAction)
        Button {
          Task { if await model.create(context: context) { close() } }
        } label: {
          if model.isCreating { ProgressView().controlSize(.small) } else { Text("Create") }
        }
        .keyboardShortcut(.defaultAction)
        .disabled(!model.canCreate || model.isCreating)
      }
      .padding(20)
    }
    .frame(minWidth: 520, minHeight: 440)
    .onAppear { model.reset() }
  }

  private var namespaces: [String] {
    let names = context.session.allNamespaceNames
    return names.contains(model.namespace) ? names : [model.namespace] + names
  }
}
