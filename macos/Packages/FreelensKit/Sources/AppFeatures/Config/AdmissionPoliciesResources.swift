/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import DesignSystem
import Foundation
import KubeKit
import SwiftUI

// MARK: Validating admission policies

/// The validating admission policies of a cluster: the list at `/validatingadmissionpolicies`
/// (`ValidatingAdmissionPolicies`) and the details of a policy (`ValidatingAdmissionPolicyDetails`).
@MainActor
enum ValidatingAdmissionPoliciesResources {
  static let path = "/validatingadmissionpolicies"

  static var registrations: [ClusterResourceRegistration] {
    [.list(path, list)]
  }

  enum Column {
    static let name = "name"
    static let validations = "validations"
    static let age = "age"
  }

  static var kind: ResourceKind<ValidatingAdmissionPolicy> {
    ResourceKind(
      ValidatingAdmissionPolicy.self,
      details: { policy, _ in AnyView(ValidatingAdmissionPolicyDetailsSection(policy: policy)) })
  }

  static var list: ResourceList<ValidatingAdmissionPolicy> {
    ResourceList(
      kind: kind, title: "Validating Admission Policies", tableId: "config_validating_admission_policies",
      searchPlaceholder: "Search...", searchFilters: [{ $0.searchFields }, { $0.labelStrings }], isConfigurable: true
    ) { _ in
      [
        .text(id: Column.name, title: "Name", minWidth: 120, idealWidth: 280) { $0.name },
        ResourceColumn(
          id: Column.validations, title: "Validations", minWidth: 80, idealWidth: 100,
          sortKey: { .number(Double($0.validations.count)) }
        ) { Text(String($0.validations.count)) },
        .age(id: Column.age),
      ]
    }
  }
}

/// What the details of a policy show of its match constraints and parameter kind, as text.
enum AdmissionPolicyDetails {
  /// `[apiVersion, kind].filter(Boolean).join("/")`.
  static func paramKind(_ kind: ParamKind?) -> String? {
    guard let kind else { return nil }
    return [kind.apiVersion, kind.kind].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: "/")
  }

  /// The rows of a selector: its requirements, or `All` when it has none; `nil` when it is not set.
  static func selector(_ selector: LabelSelector?) -> [String]? {
    selector.map(ConfigRules.requirements)
  }
}

struct ValidatingAdmissionPolicyDetailsSection: View {
  let policy: ValidatingAdmissionPolicy

  var body: some View {
    DetailRow("API version", value: policy.apiVersion)
    DetailRow("Failure Policy", value: policy.failurePolicy)
    if let paramKind = AdmissionPolicyDetails.paramKind(policy.paramKind) {
      DetailRow("Param Kind", value: paramKind)
    }
    AdmissionExpressionRows(title: "Match Conditions", rows: policy.matchConditions.map { ($0.name, $0.expression) })
    AdmissionExpressionRows(title: "Variables", rows: policy.variables.map { ($0.name, $0.expression) })
    DetailSectionTitle("Validations")
    if policy.validations.isEmpty {
      ConfigEmptyNote(text: "No validations set")
    }
    ForEach(Array(policy.validations.enumerated()), id: \.offset) { _, validation in
      DetailRow("Expression", value: validation.expression)
      if let message = validation.message, !message.isEmpty { DetailRow("Message", value: message) }
      if let expression = validation.messageExpression, !expression.isEmpty {
        DetailRow("Message Expression", value: expression)
      }
      if let reason = validation.reason, !reason.isEmpty { DetailRow("Reason", value: reason) }
    }
    AdmissionExpressionRows(
      title: "Audit Annotations", rows: policy.auditAnnotations.map { ($0.key, $0.valueExpression) })
    if let constraints = policy.matchConstraints {
      AdmissionMatchSection(title: "Match Constraints", match: constraints)
    }
  }
}

// MARK: Validating admission policy bindings

/// The validating admission policy bindings of a cluster: the list at
/// `/validatingadmissionpolicybindings` (`ValidatingAdmissionPolicyBindings`) and the details of a
/// binding (`ValidatingAdmissionPolicyBindingDetails`).
@MainActor
enum ValidatingAdmissionPolicyBindingsResources {
  static let path = "/validatingadmissionpolicybindings"

  static var registrations: [ClusterResourceRegistration] {
    [.list(path, list)]
  }

  enum Column {
    static let name = "name"
    static let policy = "policy"
    static let actions = "actions"
    static let age = "age"
  }

  static var kind: ResourceKind<ValidatingAdmissionPolicyBinding> {
    ResourceKind(
      ValidatingAdmissionPolicyBinding.self,
      details: { binding, _ in AnyView(ValidatingAdmissionPolicyBindingDetailsSection(binding: binding)) })
  }

  static var list: ResourceList<ValidatingAdmissionPolicyBinding> {
    ResourceList(
      kind: kind, title: "Validating Admission Policy Bindings",
      tableId: "config_validating_admission_policy_bindings", searchPlaceholder: "Search...",
      searchFilters: [{ $0.searchFields }, { $0.labelStrings }], isConfigurable: true
    ) { _ in
      [
        .text(id: Column.name, title: "Name", minWidth: 120, idealWidth: 280) { $0.name },
        .text(id: Column.policy, title: "Policy", minWidth: 120, idealWidth: 240) { $0.policyName ?? "" },
        .text(id: Column.actions, title: "Actions", minWidth: 80, idealWidth: 160) {
          $0.validationActions.joined(separator: ", ")
        },
        .age(id: Column.age),
      ]
    }
  }
}

struct ValidatingAdmissionPolicyBindingDetailsSection: View {
  let binding: ValidatingAdmissionPolicyBinding

  var body: some View {
    DetailRow("API version", value: binding.apiVersion)
    DetailRow("Policy Name", value: binding.policyName)
    DetailRow("Validation Actions", value: binding.validationActions.joined(separator: ", "))
    AdmissionParamRefSection(paramRef: binding.paramRef)
    if let match = binding.matchResources {
      AdmissionMatchSection(title: "Match Resources", match: match)
    }
  }
}

// MARK: Mutating admission policies

/// The mutating admission policies of a cluster: the list at `/mutatingadmissionpolicies`
/// (`MutatingAdmissionPolicies`) and the details of a policy (`MutatingAdmissionPolicyDetails`).
@MainActor
enum MutatingAdmissionPoliciesResources {
  static let path = "/mutatingadmissionpolicies"

  static var registrations: [ClusterResourceRegistration] {
    [.list(path, list)]
  }

  enum Column {
    static let name = "name"
    static let mutations = "mutations"
    static let age = "age"
  }

  static var kind: ResourceKind<MutatingAdmissionPolicy> {
    ResourceKind(
      MutatingAdmissionPolicy.self,
      details: { policy, _ in AnyView(MutatingAdmissionPolicyDetailsSection(policy: policy)) })
  }

  static var list: ResourceList<MutatingAdmissionPolicy> {
    ResourceList(
      kind: kind, title: "Mutating Admission Policies", tableId: "config_mutating_admission_policies",
      searchPlaceholder: "Search...", searchFilters: [{ $0.searchFields }, { $0.labelStrings }], isConfigurable: true
    ) { _ in
      [
        .text(id: Column.name, title: "Name", minWidth: 120, idealWidth: 280) { $0.name },
        ResourceColumn(
          id: Column.mutations, title: "Mutations", minWidth: 80, idealWidth: 100,
          sortKey: { .number(Double($0.mutations.count)) }
        ) { Text(String($0.mutations.count)) },
        .age(id: Column.age),
      ]
    }
  }
}

/// The lines of a mutation of a mutating admission policy: the patch type, and the expression of
/// the patch when it has one (the apply configuration, then the JSON patch).
enum MutationDetails {
  static func rows(_ mutation: Mutation) -> [(name: String, value: String?)] {
    var rows: [(String, String?)] = [("Patch Type", mutation.patchType)]
    if let expression = mutation.applyConfiguration?.expression, !expression.isEmpty {
      rows.append(("Expression", expression))
    }
    if let expression = mutation.jsonPatch?.expression, !expression.isEmpty {
      rows.append(("Expression", expression))
    }
    return rows
  }
}

struct MutatingAdmissionPolicyDetailsSection: View {
  let policy: MutatingAdmissionPolicy

  var body: some View {
    DetailRow("API version", value: policy.apiVersion)
    DetailRow("Failure Policy", value: policy.failurePolicy)
    DetailRow("Reinvocation Policy", value: policy.reinvocationPolicy)
    if let paramKind = AdmissionPolicyDetails.paramKind(policy.paramKind) {
      DetailRow("Param Kind", value: paramKind)
    }
    AdmissionExpressionRows(title: "Match Conditions", rows: policy.matchConditions.map { ($0.name, $0.expression) })
    AdmissionExpressionRows(title: "Variables", rows: policy.variables.map { ($0.name, $0.expression) })
    DetailSectionTitle("Mutations")
    if policy.mutations.isEmpty {
      ConfigEmptyNote(text: "No mutations set")
    }
    ForEach(Array(policy.mutations.enumerated()), id: \.offset) { _, mutation in
      ForEach(Array(MutationDetails.rows(mutation).enumerated()), id: \.offset) { _, row in
        DetailRow(row.name, value: row.value)
      }
    }
    if let constraints = policy.matchConstraints {
      AdmissionMatchSection(title: "Match Constraints", match: constraints)
    }
  }
}

// MARK: Mutating admission policy bindings

/// The mutating admission policy bindings of a cluster: the list at `/mutatingadmissionpolicybindings`
/// (`MutatingAdmissionPolicyBindings`) and the details of a binding
/// (`MutatingAdmissionPolicyBindingDetails`).
@MainActor
enum MutatingAdmissionPolicyBindingsResources {
  static let path = "/mutatingadmissionpolicybindings"

  static var registrations: [ClusterResourceRegistration] {
    [.list(path, list)]
  }

  enum Column {
    static let name = "name"
    static let policy = "policy"
    static let age = "age"
  }

  static var kind: ResourceKind<MutatingAdmissionPolicyBinding> {
    ResourceKind(
      MutatingAdmissionPolicyBinding.self,
      details: { binding, _ in AnyView(MutatingAdmissionPolicyBindingDetailsSection(binding: binding)) })
  }

  static var list: ResourceList<MutatingAdmissionPolicyBinding> {
    ResourceList(
      kind: kind, title: "Mutating Admission Policy Bindings", tableId: "config_mutating_admission_policy_bindings",
      searchPlaceholder: "Search...", searchFilters: [{ $0.searchFields }, { $0.labelStrings }], isConfigurable: true
    ) { _ in
      [
        .text(id: Column.name, title: "Name", minWidth: 120, idealWidth: 280) { $0.name },
        .text(id: Column.policy, title: "Policy", minWidth: 120, idealWidth: 240) { $0.policyName ?? "" },
        .age(id: Column.age),
      ]
    }
  }
}

struct MutatingAdmissionPolicyBindingDetailsSection: View {
  let binding: MutatingAdmissionPolicyBinding

  var body: some View {
    DetailRow("API version", value: binding.apiVersion)
    DetailRow("Policy Name", value: binding.policyName)
    AdmissionParamRefSection(paramRef: binding.paramRef)
    if let match = binding.matchResources {
      AdmissionMatchSection(title: "Match Resources", match: match)
    }
  }
}

// MARK: Shared parts of the details

/// A titled group of rows of a name and an expression, left out when it has none.
private struct AdmissionExpressionRows: View {
  let title: String
  let rows: [(String, String)]

  var body: some View {
    if !rows.isEmpty {
      DetailSectionTitle(title)
      ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
        DetailRow(row.0, value: row.1)
      }
    }
  }
}

/// `Param Ref` of a binding: the name, namespace and not-found action that are set.
private struct AdmissionParamRefSection: View {
  let paramRef: ParamRef?

  var body: some View {
    if let paramRef {
      DetailSectionTitle("Param Ref")
      if let name = paramRef.name, !name.isEmpty { DetailRow("Name", value: name) }
      if let namespace = paramRef.namespace, !namespace.isEmpty { DetailRow("Namespace", value: namespace) }
      if let action = paramRef.parameterNotFoundAction, !action.isEmpty {
        DetailRow("Parameter Not Found Action", value: action)
      }
    }
  }
}

/// The match policy, the selectors (`AdmissionPolicySelectors`) and the resource rules.
private struct AdmissionMatchSection: View {
  let title: String
  let match: MatchResources

  var body: some View {
    DetailSectionTitle(title)
    if let policy = match.matchPolicy, !policy.isEmpty { DetailRow("Match Policy", value: policy) }
    selector("Namespace Selector", match.namespaceSelector)
    selector("Object Selector", match.objectSelector)
    ConfigRulesRow(name: "Resource Rules", rules: (match.resourceRules ?? []).map(ConfigRules.lines))
  }

  @ViewBuilder
  private func selector(_ name: String, _ selector: LabelSelector?) -> some View {
    if let requirements = AdmissionPolicyDetails.selector(selector) {
      DetailRow(name) {
        if requirements.isEmpty {
          Text("All")
        } else {
          FlowLayout(spacing: 4) {
            ForEach(Array(requirements.enumerated()), id: \.offset) { _, requirement in
              Badge(requirement)
            }
          }
        }
      }
    }
  }
}
