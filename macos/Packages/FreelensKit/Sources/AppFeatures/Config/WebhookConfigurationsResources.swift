/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import DesignSystem
import Foundation
import KubeKit
import SwiftUI

/// The lists of the two webhook configurations differ in their kind and strings only.
@MainActor
enum WebhookConfigurationLists {
  enum Column {
    static let name = "name"
    static let webhooks = "webhooks"
    static let age = "age"
  }

  static func columns<T: KubeModel>(webhooks: @escaping @Sendable (T) -> [Webhook]) -> [ResourceColumn<T>] {
    [
      .text(id: Column.name, title: "Name", minWidth: 120, idealWidth: 280) { $0.name },
      ResourceColumn(
        id: Column.webhooks, title: "Webhooks", minWidth: 80, idealWidth: 100,
        sortKey: { .number(Double(webhooks($0).count)) }
      ) { Text(String(webhooks($0).count)) },
      .age(id: Column.age),
    ]
  }
}

/// The mutating webhook configurations of a cluster: the list at `/mutatingwebhookconfigurations`
/// (`MutatingWebhookConfigurations`) and the details of a configuration (`MutatingWebhookDetails`).
@MainActor
enum MutatingWebhookConfigurationsResources {
  static let path = "/mutatingwebhookconfigurations"

  static var registrations: [ClusterResourceRegistration] {
    [.list(path, list)]
  }

  static var kind: ResourceKind<MutatingWebhookConfiguration> {
    ResourceKind(
      MutatingWebhookConfiguration.self,
      details: { config, _ in
        AnyView(WebhookConfigurationDetailsSection(apiVersion: config.apiVersion, webhooks: config.webhooks ?? []))
      })
  }

  static var list: ResourceList<MutatingWebhookConfiguration> {
    ResourceList(
      kind: kind, title: "Mutating Webhook Configs", tableId: "config_mutating_webhook_configurations",
      searchPlaceholder: "Search...", searchFilters: [{ $0.searchFields }, { $0.labelStrings }], isConfigurable: true
    ) { _ in
      WebhookConfigurationLists.columns { $0.webhooks ?? [] }
    }
  }
}

/// The validating webhook configurations of a cluster: the list at `/validatingwebhookconfigurations`
/// (`ValidatingWebhookConfigurations`) and the details of a configuration (`ValidatingWebhookDetails`).
@MainActor
enum ValidatingWebhookConfigurationsResources {
  static let path = "/validatingwebhookconfigurations"

  static var registrations: [ClusterResourceRegistration] {
    [.list(path, list)]
  }

  static var kind: ResourceKind<ValidatingWebhookConfiguration> {
    ResourceKind(
      ValidatingWebhookConfiguration.self,
      details: { config, _ in
        AnyView(WebhookConfigurationDetailsSection(apiVersion: config.apiVersion, webhooks: config.webhooks ?? []))
      })
  }

  static var list: ResourceList<ValidatingWebhookConfiguration> {
    ResourceList(
      kind: kind, title: "Validating Webhook Configs", tableId: "config_validating_webhook_configurations",
      searchPlaceholder: "Search...", searchFilters: [{ $0.searchFields }, { $0.labelStrings }], isConfigurable: true
    ) { _ in
      WebhookConfigurationLists.columns { $0.webhooks ?? [] }
    }
  }
}

/// What the details show of one webhook (`WebhookConfig`), as text for the view to lay out.
struct WebhookDetails: Equatable {
  /// The name and namespace of the service of the client config, when it calls a service.
  var clientConfig: [String]
  var matchPolicy: String?
  var failurePolicy: String?
  var admissionReviewVersions: String?
  var reinvocationPolicy: String?
  var sideEffects: String?
  var timeoutSeconds: String?
  var namespaceSelector: Selector?
  var objectSelector: Selector?
  var rules: [[String]]

  /// A selector of a webhook: its expressions as lines, and its labels as `key=value`.
  struct Selector: Equatable {
    var expressions: [[String]]
    var labels: [String]?
  }

  init(_ webhook: Webhook) {
    var config: [String] = []
    if let service = webhook.clientConfig?.service, !service.name.isEmpty {
      config = ["Name: \(service.name)", "Namespace: \(service.namespace ?? "")"]
    }
    clientConfig = config
    matchPolicy = webhook.matchPolicy
    failurePolicy = webhook.failurePolicy
    admissionReviewVersions = webhook.admissionReviewVersions?.joined(separator: ", ")
    reinvocationPolicy = webhook.reinvocationPolicy.flatMap { $0.isEmpty ? nil : $0 }
    sideEffects = webhook.sideEffects
    timeoutSeconds = webhook.timeoutSeconds.map(String.init)
    namespaceSelector = Self.selector(webhook.namespaceSelector)
    objectSelector = Self.selector(webhook.objectSelector)
    rules = (webhook.rules ?? []).map(ConfigRules.lines)
  }

  static func selector(_ selector: LabelSelector?) -> Selector? {
    guard let selector else { return nil }
    return Selector(
      expressions: (selector.matchExpressions ?? []).map {
        ["Key: \($0.key)", "Operator: \($0.operator)", "Values: \(($0.values ?? []).joined(separator: ", "))"]
      },
      labels: selector.matchLabels.map { JSKeyOrder.entries($0).map { "\($0.key)=\($0.value)" } })
  }
}

/// The API version of a webhook configuration and each of its webhooks.
struct WebhookConfigurationDetailsSection: View {
  let apiVersion: String?
  let webhooks: [Webhook]

  var body: some View {
    DetailRow("API version", value: apiVersion)
    DetailSectionTitle("Webhooks")
    if webhooks.isEmpty {
      ConfigEmptyNote(text: "No webhooks set")
    }
    ForEach(Array(webhooks.enumerated()), id: \.offset) { _, webhook in
      WebhookConfigView(webhook: webhook)
    }
  }
}

private struct WebhookConfigView: View {
  let webhook: Webhook

  var body: some View {
    let details = WebhookDetails(webhook)
    DetailRow("Name") { Text(webhook.name).bold() }
    DetailRow("Client Config") {
      ConfigLines(lines: details.clientConfig)
    }
    DetailRow("Match Policy", value: details.matchPolicy)
    DetailRow("Failure Policy", value: details.failurePolicy)
    DetailRow("Admission Review Versions", value: details.admissionReviewVersions)
    if let policy = details.reinvocationPolicy {
      DetailRow("Reinvocation Policy", value: policy)
    }
    DetailRow("Side Effects", value: details.sideEffects)
    DetailRow("Timeout Seconds", value: details.timeoutSeconds)
    selector("Namespace Selector", details.namespaceSelector)
    selector("Object Selector", details.objectSelector)
    ConfigRulesRow(name: "Rules", rules: details.rules)
  }

  @ViewBuilder
  private func selector(_ name: String, _ selector: WebhookDetails.Selector?) -> some View {
    DetailRow(name) {
      if let selector {
        VStack(alignment: .leading, spacing: 4) {
          Text("Match Expressions:")
          ForEach(Array(selector.expressions.enumerated()), id: \.offset) { _, lines in
            ConfigLines(lines: lines)
          }
          if let labels = selector.labels {
            Text("Match Labels:")
            FlowLayout(spacing: 4) {
              ForEach(Array(labels.enumerated()), id: \.offset) { _, label in
                Badge(label)
              }
            }
          }
        }
      }
    }
  }
}
