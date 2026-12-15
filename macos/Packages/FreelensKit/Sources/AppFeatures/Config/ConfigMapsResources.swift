/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import AppKit
import DesignSystem
import Foundation
import KubeKit
import Observation
import SwiftUI

/// The config maps of a cluster: the list at `/configmaps` (`ConfigMaps`) and the details of a
/// config map (`ConfigMapDetails`), which edit the data of the map.
@MainActor
enum ConfigMapsResources {
  static let path = "/configmaps"

  static var registrations: [ClusterResourceRegistration] {
    [.list(path, list)]
  }

  enum Column {
    static let name = "name"
    static let namespace = "namespace"
    static let keys = "keys"
    static let age = "age"
  }

  static var kind: ResourceKind<ConfigMap> {
    ResourceKind(
      ConfigMap.self,
      details: { map, context in AnyView(ConfigMapDetailsSection(map: map, context: context)) })
  }

  static var list: ResourceList<ConfigMap> {
    ResourceList(
      kind: kind, title: "Config Maps", tableId: "configuration_configmaps",
      searchFilters: [{ $0.searchFields }, { $0.keys }], isConfigurable: true, columns: columns)
  }

  static func columns(_ context: ResourceContext) -> [ResourceColumn<ConfigMap>] {
    [
      .text(id: Column.name, title: "Name", minWidth: 120, idealWidth: 240) { $0.name },
      ResourceColumn(
        id: Column.namespace, title: "Namespace", minWidth: 80, idealWidth: 140, sortKey: { .text($0.namespace ?? "") }
      ) { ResourceCells.namespaceBadge($0.namespace ?? "", context: context) },
      ResourceColumn(
        id: Column.keys, title: "Keys", minWidth: 120, idealWidth: 240,
        sortKey: { .list($0.keys.map { .text($0) }) }
      ) { ResourceCells.text($0.keys.joined(separator: ", ")) },
      .age(id: Column.age),
    ]
  }
}

/// The data of a config map that the user edits, and its save. A change of the config map in the
/// cluster that leaves the data as it was keeps the edits.
@MainActor
@Observable
final class ConfigMapDataModel {
  private(set) var keys: [String] = []
  private(set) var values: [String: String] = [:]
  private(set) var isSaving = false
  @ObservationIgnored private var shown: [String: String]?

  init(data: [String: String]?) {
    showData(data)
  }

  /// Shows the newest data when it changed since it was last shown.
  func update(data: [String: String]?) {
    if data != shown { showData(data) }
  }

  private func showData(_ data: [String: String]?) {
    shown = data
    keys = JSKeyOrder.keys(data ?? [:])
    values = data ?? [:]
  }

  func edit(_ key: String, to value: String) {
    values[key] = value
  }

  /// Puts the edited data in the config map, as `configMapStore.update(configMap, { ...configMap, data })`.
  func save(_ map: ConfigMap, client: KubeClient, notifications: NotificationStore?) async {
    isSaving = true
    defer { isSaving = false }
    do {
      var updated = map
      updated.data = Dictionary(uniqueKeysWithValues: keys.map { ($0, values[$0] ?? "") })
      _ = try await client.update(
        ConfigMap.self, resource: ConfigMap.resource, name: map.name, namespace: map.namespace,
        body: try JSONEncoder().encode(updated))
      var message = AttributedString("ConfigMap ")
      var name = AttributedString(map.name)
      name.inlinePresentationIntent = .stronglyEmphasized
      message += name
      message += AttributedString(" successfully updated.")
      notifications?.showSuccess(message)
    } catch {
      notifications?.showError("Failed to save config map: \(ResourceErrors.message(error))")
    }
  }
}

/// The data of a config map, each value in an editor, and the Save button.
struct ConfigMapDetailsSection: View {
  let map: ConfigMap
  let context: ResourceContext
  @State private var model: ConfigMapDataModel

  init(map: ConfigMap, context: ResourceContext) {
    self.map = map
    self.context = context
    _model = State(initialValue: ConfigMapDataModel(data: map.data))
  }

  var body: some View {
    Group {
      if !model.keys.isEmpty {
        DetailSectionTitle("Data")
        ForEach(model.keys, id: \.self) { key in
          ConfigValueEditor(
            name: key,
            text: Binding {
              model.values[key] ?? ""
            } set: {
              model.edit(key, to: $0)
            },
            copyText: model.values[key] ?? "")
        }
        Button {
          Task { await model.save(map, client: context.session.client, notifications: context.resources.notifications) }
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
    }
    .onChange(of: map.data) { _, data in model.update(data: data) }
  }
}

/// A named value in a multi-line editor of monospaced text, with a button that copies it.
struct ConfigValueEditor<Accessory: View>: View {
  let name: String
  @Binding var text: String
  let copyText: String
  let accessory: Accessory
  @State private var didCopy = false

  init(
    name: String, text: Binding<String>, copyText: String, @ViewBuilder accessory: () -> Accessory = { EmptyView() }
  ) {
    self.name = name
    _text = text
    self.copyText = copyText
    self.accessory = accessory()
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 4) {
      Text(name)
        .foregroundStyle(.secondary)
        .textSelection(.enabled)
      HStack(alignment: .top, spacing: 6) {
        TextField(name, text: $text, axis: .vertical)
          .textFieldStyle(.roundedBorder)
          .font(.system(.callout, design: .monospaced))
          .lineLimit(1...12)
          .accessibilityLabel(name)
        accessory
        Button {
          NSPasteboard.general.clearContents()
          NSPasteboard.general.setString(copyText, forType: .string)
          didCopy = true
        } label: {
          Image(systemName: didCopy ? "checkmark" : "doc.on.doc")
        }
        .buttonStyle(.borderless)
        .help("Copy")
        .accessibilityLabel("Copy \(name)")
      }
    }
    .padding(.vertical, 6)
  }
}
