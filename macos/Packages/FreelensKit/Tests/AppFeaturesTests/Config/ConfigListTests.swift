/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import DesignSystem
import Foundation
import KubeKit
import SidecarClient
import Testing

@testable import AppFeatures

@MainActor
@Suite struct ConfigPagesTests {
  @Test func registersAPageForEveryConfigItemOfTheSidebar() {
    let resources = ClusterResources(
      registrations: ConfigResources.registrations, notifications: nil, defaults: ResourceKitFixtures.defaults())
    let paths = [
      "/configmaps", "/secrets", "/resourcequotas", "/limitranges", "/hpa", "/vpa", "/poddisruptionbudgets",
      "/runtimeclasses", "/priorityclasses", "/leases", "/mutatingwebhookconfigurations",
      "/validatingwebhookconfigurations", "/validatingadmissionpolicies", "/validatingadmissionpolicybindings",
      "/mutatingadmissionpolicies", "/mutatingadmissionpolicybindings",
    ]
    for path in paths {
      #expect(resources.page(for: path) != nil, "no page at \(path)")
    }
    #expect(ConfigResources.registrations.count == 16)
  }

  @Test func theSidebarItemsOfTheConfigSectionNameTheSamePaths() {
    let sidebar = ClusterSidebarMenu.entries.filter { $0.parentId == ClusterSidebarMenu.ID.config }.compactMap(\.path)
    let registered = Set(ConfigResources.registrations.flatMap(\.pages).map(\.path))
    #expect(Set(sidebar) == registered)
  }

  @Test func registersTheKindsForTheDetailsPanel() {
    let resources = ClusterResources(
      registrations: ConfigResources.registrations, notifications: nil, defaults: ResourceKitFixtures.defaults())
    let link = ResourceLink(resource: Secret.resource, name: "creds", namespace: "default")
    #expect(resources.kind(for: link) != nil)
    let policy = ResourceLink(resource: MutatingAdmissionPolicy.resource, name: "p", namespace: nil)
    #expect(resources.kind(for: policy) != nil)
  }
}

@MainActor
@Suite struct ConfigMapListTests {
  @Test func hasTheColumnsOfTheElectronList() {
    let context = ConfigFixtures.context()
    let columns = ConfigMapsResources.columns(context)
    #expect(columns.map(\.id) == ["name", "namespace", "keys", "age"])
    #expect(columns.map(\.title) == ["Name", "Namespace", "Keys", "Age"])
    #expect(columns.allSatisfy { $0.sortKey != nil })
    let list = ConfigMapsResources.list
    #expect(list.tableId == "configuration_configmaps")
    #expect(list.title == "Config Maps")
    #expect(list.searchPrompt == "Search Config Maps...")
    #expect(list.isConfigurable)
    #expect(list.add == nil)
  }

  @Test func searchesTheLabelsAndTheKeys() {
    let map = ConfigFixtures.configMap()
    let texts = ConfigMapsResources.list.searchFilters.flatMap { $0(map) }
    #expect(texts.contains("settings"))
    #expect(texts.contains("app=web"))
    #expect(texts.contains("a"))
    #expect(texts.contains("b"))
  }

  @Test func sortsByTheKeysAsAListAndByAgeNewestFirst() throws {
    let columns = ConfigMapsResources.columns(ConfigFixtures.context())
    let keys = try #require(columns.first { $0.id == "keys" }?.sortKey)
    #expect(keys(ConfigFixtures.configMap()) == .list([.text("a"), .text("b")]))
    let age = try #require(columns.first { $0.id == "age" }?.sortKey)
    let old = ConfigFixtures.configMap("old")
    var newer = old
    newer.metadata.creationTimestamp = "2026-02-01T10:00:00Z"
    #expect(
      ListSorting.sorted([old, newer], by: age, direction: .asc).map(\.metadata.creationTimestamp) == [
        "2026-02-01T10:00:00Z", "2026-01-01T10:00:00Z",
      ])
  }

  @Test func listsTheKeysInTheOrderOfTheObject() {
    let map = ConfigFixtures.configMap(data: #"{"b":"1","10":"x","a":"2","2":"y"}"#)
    // JavaScript puts the integer keys first, in numeric order; the others are in byte order.
    #expect(map.keys == ["2", "10", "a", "b"])
  }
}

@MainActor
@Suite struct SecretListTests {
  @Test func hasTheColumnsOfTheElectronList() {
    let columns = SecretsResources.columns(ConfigFixtures.context())
    #expect(columns.map(\.id) == ["name", "namespace", "keys", "type", "age"])
    #expect(columns.map(\.title) == ["Name", "Namespace", "Keys", "Type", "Age"])
    #expect(columns.allSatisfy { $0.sortKey != nil })
    let list = SecretsResources.list
    #expect(list.tableId == "configuration_secrets")
    #expect(list.searchPrompt == "Search Secrets...")
    #expect(list.isConfigurable)
  }

  @Test func hasAnAddButtonThatCreatesASecret() {
    #expect(SecretsResources.list.add?.help == "Create new Secret")
  }

  @Test func searchesTheKeysAndSortsByType() throws {
    let secret = ConfigFixtures.secret()
    let texts = SecretsResources.list.searchFilters.flatMap { $0(secret) }
    #expect(texts.contains("user"))
    #expect(texts.contains("pass"))
    let columns = SecretsResources.columns(ConfigFixtures.context())
    let type = try #require(columns.first { $0.id == "type" }?.sortKey)
    #expect(type(secret) == .text("Opaque"))
  }
}

@MainActor
@Suite struct ResourceQuotaListTests {
  @Test func hasTheColumnsOfTheElectronList() {
    let columns = ResourceQuotasResources.columns(ConfigFixtures.context())
    #expect(columns.map(\.id) == ["name", "namespace", "age"])
    #expect(columns.map(\.title) == ["Name", "Namespace", "Age"])
    let list = ResourceQuotasResources.list
    #expect(list.tableId == "configuration_quotas")
    #expect(list.searchPrompt == "Search Resource Quotas...")
    #expect(list.add?.help == "Create new ResourceQuota")
  }
}

@MainActor
@Suite struct LimitRangeListTests {
  @Test func hasTheColumnsOfTheElectronList() {
    let columns = LimitRangesResources.columns(ConfigFixtures.context())
    #expect(columns.map(\.id) == ["name", "namespace", "age"])
    let list = LimitRangesResources.list
    #expect(list.tableId == "configuration_limitranges")
    #expect(list.searchPrompt == "Search Limit Ranges...")
    #expect(list.add == nil)
    let range: LimitRange = ConfigFixtures.object(
      #"{"metadata":{"name":"lr","namespace":"team"},"spec":{"limits":[{"type":"Container"}]}}"#)
    // The search looks at the name and the namespace only.
    #expect(list.searchFilters.flatMap { $0(range) } == ["lr", "team"])
  }
}

@MainActor
@Suite struct AutoscalerListTests {
  @Test func hasTheColumnsOfTheHorizontalList() throws {
    let columns = HorizontalPodAutoscalersResources.columns(ConfigFixtures.context())
    #expect(
      columns.map(\.id) == ["name", "namespace", "metrics", "min-pods", "max-pods", "replicas", "age", "conditions"])
    #expect(
      columns.map(\.title) == [
        "Name", "Namespace", "Metrics", "Min Pods", "Max Pods", "Replicas", "Age", "Conditions",
      ])
    #expect(columns.filter { $0.sortKey == nil }.map(\.id) == ["metrics", "conditions"])
    #expect(HorizontalPodAutoscalersResources.list.tableId == "configuration_hpa")
    #expect(HorizontalPodAutoscalersResources.list.title == "Horizontal Pod Autoscalers")
  }

  @Test func hasTheColumnsOfTheVerticalList() {
    let columns = VerticalPodAutoscalersResources.columns(ConfigFixtures.context())
    #expect(columns.map(\.id) == ["name", "namespace", "mode", "age", "conditions"])
    #expect(columns.map(\.title) == ["Name", "Namespace", "Mode", "Age", "Conditions"])
    #expect(columns.filter { $0.sortKey == nil }.map(\.id) == ["mode", "conditions"])
    #expect(VerticalPodAutoscalersResources.list.tableId == "configuration_vpa")
  }
}

@MainActor
@Suite struct BudgetAndClassListTests {
  @Test func hasTheColumnsOfThePodDisruptionBudgetList() {
    let columns = PodDisruptionBudgetsResources.columns(ConfigFixtures.context())
    #expect(
      columns.map(\.id) == [
        "name", "namespace", "min-available", "max-unavailable", "current-healthy", "desired-healthy", "age",
      ])
    #expect(
      columns.map(\.title) == [
        "Name", "Namespace", "Min Available", "Max Unavailable", "Current Healthy", "Desired Healthy", "Age",
      ])
    #expect(PodDisruptionBudgetsResources.list.tableId == "configuration_distribution_budgets")
  }

  @Test func hasTheColumnsOfThePriorityClassList() throws {
    let columns = PriorityClassesResources.columns(ConfigFixtures.context())
    #expect(columns.map(\.id) == ["name", "value", "global-default", "age"])
    #expect(columns.map(\.title) == ["Name", "Value", "Global Default", "Age"])
    #expect(PriorityClassesResources.list.tableId == "configuration_priority_classes")
    let low: PriorityClass = ConfigFixtures.object(#"{"metadata":{"name":"low"},"value":10}"#)
    let high: PriorityClass = ConfigFixtures.object(#"{"metadata":{"name":"high"},"value":1000,"globalDefault":true}"#)
    let none: PriorityClass = ConfigFixtures.object(#"{"metadata":{"name":"none"}}"#)
    let key = try #require(columns.first { $0.id == "value" }?.sortKey)
    #expect(ListSorting.sorted([high, low, none], by: key, direction: .asc).map(\.name) == ["none", "low", "high"])
    let flag = try #require(columns.first { $0.id == "global-default" }?.sortKey)
    #expect(flag(high) == .text("true"))
    #expect(flag(low) == .text("false"))
  }

  @Test func hasTheColumnsOfTheRuntimeClassAndLeaseLists() {
    let runtime = RuntimeClassesResources.columns(ConfigFixtures.context())
    #expect(runtime.map(\.id) == ["name", "handler", "age"])
    #expect(RuntimeClassesResources.list.tableId == "configuration_runtime_classes")
    let leases = LeasesResources.columns(ConfigFixtures.context())
    #expect(leases.map(\.id) == ["name", "namespace", "holder", "age"])
    #expect(leases.map(\.title) == ["Name", "Namespace", "Holder", "Age"])
    #expect(LeasesResources.list.tableId == "configuration_leases")
  }
}

@MainActor
@Suite struct AdmissionListTests {
  @Test func theWebhookListsHaveTheSearchPlaceholderOfTheHeader() {
    let mutating = MutatingWebhookConfigurationsResources.list
    #expect(mutating.title == "Mutating Webhook Configs")
    #expect(mutating.tableId == "config_mutating_webhook_configurations")
    #expect(mutating.searchPrompt == "Search...")
    let validating = ValidatingWebhookConfigurationsResources.list
    #expect(validating.title == "Validating Webhook Configs")
    #expect(validating.tableId == "config_validating_webhook_configurations")
    #expect(validating.searchPrompt == "Search...")
  }

  @Test func theWebhookListsCountTheWebhooks() throws {
    let config: MutatingWebhookConfiguration = ConfigFixtures.object(
      #"{"metadata":{"name":"hooks","labels":{"team":"a"}},"webhooks":[{"name":"x"},{"name":"y"}]}"#)
    let columns = MutatingWebhookConfigurationsResources.list.columns(ConfigFixtures.context())
    #expect(columns.map(\.id) == ["name", "webhooks", "age"])
    #expect(columns.map(\.title) == ["Name", "Webhooks", "Age"])
    let key = try #require(columns.first { $0.id == "webhooks" }?.sortKey)
    #expect(key(config) == .number(2))
    let texts = MutatingWebhookConfigurationsResources.list.searchFilters.flatMap { $0(config) }
    #expect(texts.contains("team=a"))
    let validating = ValidatingWebhookConfigurationsResources.list.columns(ConfigFixtures.context())
    #expect(validating.map(\.id) == ["name", "webhooks", "age"])
  }

  @Test func thePolicyListsHaveTheirColumns() throws {
    let context = ConfigFixtures.context()
    let validating = ValidatingAdmissionPoliciesResources.list
    #expect(validating.tableId == "config_validating_admission_policies")
    #expect(validating.searchPrompt == "Search...")
    #expect(validating.columns(context).map(\.title) == ["Name", "Validations", "Age"])
    let bindings = ValidatingAdmissionPolicyBindingsResources.list
    #expect(bindings.tableId == "config_validating_admission_policy_bindings")
    #expect(bindings.columns(context).map(\.id) == ["name", "policy", "actions", "age"])
    #expect(bindings.columns(context).map(\.title) == ["Name", "Policy", "Actions", "Age"])
    let mutating = MutatingAdmissionPoliciesResources.list
    #expect(mutating.tableId == "config_mutating_admission_policies")
    #expect(mutating.columns(context).map(\.title) == ["Name", "Mutations", "Age"])
    let mutatingBindings = MutatingAdmissionPolicyBindingsResources.list
    #expect(mutatingBindings.tableId == "config_mutating_admission_policy_bindings")
    #expect(mutatingBindings.columns(context).map(\.id) == ["name", "policy", "age"])
  }

  @Test func thePolicyListsShowTheCountsAndTheActions() throws {
    let context = ConfigFixtures.context()
    let policy: ValidatingAdmissionPolicy = ConfigFixtures.object(
      #"{"metadata":{"name":"p"},"spec":{"validations":[{"expression":"a"},{"expression":"b"},{"expression":"c"}]}}"#)
    let count = try #require(
      ValidatingAdmissionPoliciesResources.list.columns(context).first { $0.id == "validations" }?.sortKey)
    #expect(count(policy) == .number(3))
    let binding: ValidatingAdmissionPolicyBinding = ConfigFixtures.object(
      #"{"metadata":{"name":"b"},"spec":{"policyName":"p","validationActions":["Deny","Audit"]}}"#)
    let actions = try #require(
      ValidatingAdmissionPolicyBindingsResources.list.columns(context).first { $0.id == "actions" }?.sortKey)
    #expect(actions(binding) == .text("Deny, Audit"))
    let mutating: MutatingAdmissionPolicy = ConfigFixtures.object(
      #"{"metadata":{"name":"m"},"spec":{"mutations":[{"patchType":"JSONPatch"}]}}"#)
    let mutations = try #require(
      MutatingAdmissionPoliciesResources.list.columns(context).first { $0.id == "mutations" }?.sortKey)
    #expect(mutations(mutating) == .number(1))
  }
}
