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

/// The resource quotas of a cluster: the list at `/resourcequotas` (`ResourceQuotas`), the details
/// of a quota (`ResourceQuotaDetails`) and the dialog that creates one (`AddQuotaDialog`).
@MainActor
enum ResourceQuotasResources {
  static let path = "/resourcequotas"

  static var registrations: [ClusterResourceRegistration] {
    [.list(path, list)]
  }

  enum Column {
    static let name = "name"
    static let namespace = "namespace"
    static let age = "age"
  }

  static var kind: ResourceKind<ResourceQuota> {
    ResourceKind(
      ResourceQuota.self,
      details: { quota, _ in AnyView(ResourceQuotaDetailsSection(quota: quota)) })
  }

  static var list: ResourceList<ResourceQuota> {
    ResourceList(
      kind: kind, title: "Resource Quotas", tableId: "configuration_quotas",
      add: ResourceAdd(help: "Create new ResourceQuota") { context, close in
        AnyView(AddQuotaDialog(model: AddQuotaModel(), context: context, close: close))
      },
      searchFilters: [{ $0.searchFields }, { [$0.name] }], isConfigurable: true, columns: columns)
  }

  static func columns(_ context: ResourceContext) -> [ResourceColumn<ResourceQuota>] {
    [
      .text(id: Column.name, title: "Name", minWidth: 120, idealWidth: 240) { $0.name },
      ResourceColumn(
        id: Column.namespace, title: "Namespace", minWidth: 80, idealWidth: 140, sortKey: { .text($0.namespace ?? "") }
      ) { ResourceCells.namespaceBadge($0.namespace ?? "", context: context) },
      .age(id: Column.age),
    ]
  }
}

// MARK: Details

/// One quota of the details: its name, the used and hard values, and the usage when both are numbers.
struct QuotaUsage: Equatable {
  var name: String
  var current: String
  var max: String
  /// The value of the quota as a number and the maximum, or `nil` when either is not a number.
  var numbers: (current: Double, max: Double)?

  static func == (left: QuotaUsage, right: QuotaUsage) -> Bool {
    left.name == right.name && left.current == right.current && left.max == right.max
      && left.numbers?.current == right.numbers?.current && left.numbers?.max == right.numbers?.max
  }

  var valueText: String { "\(current) / \(max)" }

  /// 100 for a maximum of 0.
  var percent: Double? {
    numbers.map { $0.max == 0 ? 100 : $0.current / $0.max * 100 }
  }

  /// "Set: 2. Usage: 25%".
  var tooltip: String? {
    percent.map { "Set: \(max). Usage: \(ConfigText.number(($0 * 100).rounded() / 100))%" }
  }

  /// `transformUnit`.
  static func unit(_ name: String, _ value: String) -> Double? {
    if name.contains("memory") || name.contains("storage") { return KubeQuantity.bytes(value) }
    if name.contains("cpu") { return KubeQuantity.cpuCores(value) }
    return ConfigMetricUnits.number(value)
  }

  /// `renderQuotas`: a row for each hard value, in the order of the quota.
  static func usages(of quota: ResourceQuota) -> [QuotaUsage] {
    let hard = quota.status?.hard ?? [:]
    let used = quota.status?.used ?? [:]
    return JSKeyOrder.entries(hard).map { name, rawMax in
      let rawCurrent = used[name] ?? "0"
      let current = unit(name, rawCurrent)
      let max = unit(name, rawMax)
      return QuotaUsage(
        name: name, current: rawCurrent, max: rawMax,
        numbers: current.flatMap { current in max.map { (current, $0) } })
    }
  }
}

struct ResourceQuotaDetailsSection: View {
  let quota: ResourceQuota

  var body: some View {
    DetailRow("Quotas") {
      VStack(alignment: .leading, spacing: 8) {
        ForEach(QuotaUsage.usages(of: quota), id: \.name) { usage in
          VStack(alignment: .leading, spacing: 2) {
            HStack {
              Text(usage.name)
              Spacer()
              Text(usage.valueText)
                .foregroundStyle(.secondary)
            }
            if let percent = usage.percent, let numbers = usage.numbers {
              ProgressView(
                value: numbers.max == 0 ? 1 : min(numbers.current, numbers.max),
                total: numbers.max == 0 ? 1 : numbers.max
              )
              .help(usage.tooltip ?? "")
              .accessibilityLabel(usage.name)
              .accessibilityValue("\(usage.tooltip ?? "") \(ConfigText.number(percent.rounded()))%")
            }
          }
          .accessibilityElement(children: .combine)
        }
      }
    }
    let scopes = quota.scopeSelector
    if !scopes.isEmpty {
      DetailSectionTitle("Scope Selector")
      Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 6) {
        GridRow {
          Text("Operator")
          Text("Scope name")
          Text("Values")
        }
        .foregroundStyle(.secondary)
        Divider()
        ForEach(Array(scopes.enumerated()), id: \.offset) { _, selector in
          GridRow {
            Text(selector.operator)
            Text(selector.scopeName)
            Text((selector.values ?? []).joined(separator: ", "))
          }
        }
      }
      .textSelection(.enabled)
      .padding(.vertical, 4)
    }
  }
}

// MARK: Add dialog

/// The fields of the dialog that creates a resource quota.
@MainActor
@Observable
final class AddQuotaModel {
  /// The quotas the dialog can set, in this order (`getDefaultQuotas`).
  static let quotaNames = [
    "limits.cpu", "limits.memory", "requests.cpu", "requests.memory", "requests.storage", "persistentvolumeclaims",
    "count/pods", "count/persistentvolumeclaims", "count/services", "count/secrets", "count/configmaps",
    "count/replicationcontrollers", "count/deployments.apps", "count/replicasets.apps", "count/statefulsets.apps",
    "count/jobs.batch", "count/cronjobs.batch", "count/deployments.extensions",
  ]

  private(set) var name = ""
  var namespace = "default"
  var selectedQuota: String?
  private(set) var input = ""
  private(set) var quotas: [String: String] = [:]
  private(set) var isCreating = false

  /// The quotas with a value, in the order of `quotaNames`.
  var entries: [(name: String, value: String)] {
    Self.quotaNames.compactMap { name in
      guard let value = quotas[name], !value.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
      return (name, value)
    }
  }

  /// The name is lowercase.
  func setName(_ text: String) {
    name = text.lowercased()
  }

  /// The value has at most 10 characters (`maxLength`).
  func setInput(_ text: String) {
    input = String(text.prefix(10))
  }

  /// `setQuota`: sets the selected quota to the input, then clears the input.
  func setQuota() {
    guard let selectedQuota else { return }
    quotas[selectedQuota] = input
    input = ""
  }

  func clear(_ quota: String) {
    quotas[quota] = ""
  }

  var isSet: Bool { selectedQuota.flatMap { quotas[$0] }.map { !$0.isEmpty } ?? false }

  /// The quota needs a name and a namespace.
  var canCreate: Bool { !name.isEmpty && !namespace.isEmpty && AddSecretModel.isSystemName(name) }

  func body() throws -> Data {
    let hard = Dictionary(uniqueKeysWithValues: entries.map { ($0.name, JSONValue.string($0.value)) })
    return try JSONValue.object(["spec": ["hard": .object(hard)]]).serialized()
  }

  /// `addQuota`. Returns whether the dialog can close.
  func create(context: ResourceContext) async -> Bool {
    guard !name.isEmpty, !namespace.isEmpty else { return false }
    isCreating = true
    defer { isCreating = false }
    do {
      _ = try await context.session.client.create(
        ResourceQuota.self, resource: ResourceQuota.resource, name: name, namespace: namespace, body: try body())
      return true
    } catch {
      let message = ResourceErrors.message(error)
      context.resources.notifications?.showError(
        message.isEmpty ? "Unknown error occurred while creating ResourceQuota" : message)
      return false
    }
  }
}

struct AddQuotaDialog: View {
  @State var model: AddQuotaModel
  let context: ResourceContext
  let close: @MainActor () -> Void

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      Text("Create ResourceQuota")
        .font(.title3.weight(.semibold))
        .padding([.top, .horizontal], 20)
        .padding(.bottom, 8)
      Form {
        TextField(
          "Name",
          text: Binding {
            model.name
          } set: {
            model.setName($0)
          }, prompt: Text("ResourceQuota name"))
        if !model.name.isEmpty, !AddSecretModel.isSystemName(model.name) {
          Text(AddSecretModel.systemNameMessage)
            .font(.caption)
            .foregroundStyle(StatusTone.error.text)
        }
        Picker("Namespace", selection: $model.namespace) {
          ForEach(namespaces, id: \.self) { Text($0).tag($0) }
        }
        Section("Values") {
          HStack {
            Picker("Quota", selection: $model.selectedQuota) {
              Text("Select a quota..").tag(String?.none)
              ForEach(AddQuotaModel.quotaNames, id: \.self) { Text($0).tag(String?.some($0)) }
            }
            TextField(
              "Value",
              text: Binding {
                model.input
              } set: {
                model.setInput($0)
              }
            )
            .onSubmit { model.setQuota() }
            Button {
              model.setQuota()
            } label: {
              Image(systemName: model.isSet ? "pencil" : "plus")
            }
            .help("Set quota")
            .accessibilityLabel("Set quota")
          }
          ForEach(model.entries, id: \.name) { entry in
            HStack {
              Text(entry.name)
              Spacer()
              Text(entry.value)
                .foregroundStyle(.secondary)
              Button {
                model.clear(entry.name)
              } label: {
                Image(systemName: "xmark.circle")
              }
              .buttonStyle(.borderless)
              .accessibilityLabel("Clear \(entry.name)")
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
    .frame(minWidth: 520, minHeight: 420)
  }

  private var namespaces: [String] {
    let names = context.session.allNamespaceNames
    return names.contains(model.namespace) ? names : [model.namespace] + names
  }
}
