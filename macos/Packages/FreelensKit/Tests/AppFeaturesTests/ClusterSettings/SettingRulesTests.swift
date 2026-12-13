/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import DesignSystem
import SwiftUI
import Testing

@testable import AppFeatures

@Suite struct SettingRulesTests {
  @Test func resolvesOnlyTheBareTilde() {
    #expect(SettingRules.resolveTilde("~", home: "/Users/a") == "/Users/a")
    #expect(SettingRules.resolveTilde("~/", home: "/Users/a") == "/Users/a/")
    #expect(SettingRules.resolveTilde("~/bin/kubectl", home: "/Users/a") == "~/bin/kubectl")
    #expect(SettingRules.resolveTilde("/usr/bin/kubectl", home: "/Users/a") == "/usr/bin/kubectl")
  }

  @Test(arguments: ["default", "kube-system", "a.b-c", "a,b,c", "ns1,ns-2.x"])
  func acceptsSystemNames(_ value: String) {
    #expect(SettingRules.isSystemNames(value))
  }

  @Test(arguments: ["", "Default", "-a", "a-", "a,,b", "a b", "a_b", "a,", ",a", "a.", "a..b"])
  func refusesOtherNames(_ value: String) {
    #expect(!SettingRules.isSystemNames(value))
  }

  @Test func readsTheIntegerAtTheStartLikeParseInt() {
    #expect(SettingRules.parseIntOrZero("9090") == 9090)
    #expect(SettingRules.parseIntOrZero("9090abc") == 9090)
    #expect(SettingRules.parseIntOrZero("  12") == 12)
    #expect(SettingRules.parseIntOrZero("abc") == 0)
    #expect(SettingRules.parseIntOrZero("") == 0)
    #expect(SettingRules.parseIntOrZero("-5") == -5)
  }

  @Test func addsOneSlashToThePrefix() {
    #expect(SettingRules.sanitizePrefix("") == "")
    #expect(SettingRules.sanitizePrefix("prometheus") == "/prometheus")
    #expect(SettingRules.sanitizePrefix("/prometheus") == "/prometheus")
  }

  @Test func explainsWhyAPathIsNotADirectory() {
    #expect(SettingRules.directoryError(for: .kind("directory")) == nil)
    #expect(SettingRules.directoryError(for: .kind("missing")) == "the provided path does not exist.")
    #expect(
      SettingRules.directoryError(for: .kind("file")) == "the provided path is a file and not a directory.")
    #expect(
      SettingRules.directoryError(for: .failure(message: "x", code: "ENOTDIR"))
        == "a prefix of the provided path is not a directory.")
    #expect(SettingRules.directoryError(for: .failure(message: "boom", code: nil)) == "of an error: boom")
    #expect(SettingRules.directoryError(for: nil) == "of an unknown error, please try again.")
  }

  // MARK: Prometheus address

  @Test func splitsThePathIntoThreeParts() {
    var form = PrometheusFormValues()
    form.path = "monitoring/prometheus:9090"
    form.customPrefix = "prometheus"
    form.useHttps = true
    #expect(
      form.address(isOpenShift: false)
        == PrometheusAddress(
          namespace: "monitoring", service: "prometheus", port: 9090, prefix: "/prometheus", https: true))
  }

  @Test func clearsTheAddressWhenThePathIsEmptyOrIncomplete() {
    var form = PrometheusFormValues()
    #expect(form.address(isOpenShift: false) == nil)
    form.path = "monitoring/prometheus"
    #expect(form.address(isOpenShift: false) == nil)
    form.path = "monitoring/:9090"
    #expect(form.address(isOpenShift: false) == nil)
  }

  @Test func opensShiftSavesJustTheRoute() {
    var form = PrometheusFormValues()
    form.directUrl = "https://prom.example.com"
    form.bearerToken = "token"
    #expect(
      form.address(isOpenShift: true)
        == PrometheusAddress(
          namespace: "", service: "", port: 0, prefix: "", https: false, directUrl: "https://prom.example.com",
          bearerToken: "token"))
    #expect(form.address(isOpenShift: false) == nil)
  }

  @Test func showsASavedAddressAsAPath() {
    let form = PrometheusFormValues(
      saved: PrometheusAddress(namespace: "m", service: "p", port: 80, prefix: "/x", https: nil))
    #expect(form.path == "m/p:80")
    #expect(form.customPrefix == "/x")
    #expect(!form.useHttps)
  }
}

@Suite struct CustomColorCommitTests {
  @Test func theSeededColorIsNotSaved() {
    #expect(!CustomColorCommit.shouldSave(hex: "#abcdef", seeded: "#abcdef"))
    #expect(CustomColorCommit.shouldSave(hex: "#123456", seeded: "#abcdef"))
    #expect(CustomColorCommit.shouldSave(hex: "#123456", seeded: nil))
    #expect(!CustomColorCommit.shouldSave(hex: nil, seeded: nil))
  }

  @Test func aSavedUppercaseHexAndAnHslSeedTheSameHexTheyShow() throws {
    let upper = try #require(IconColorChoice.color(from: "#ABCDEF"))
    #expect(IconColorChoice.hex(of: upper) == "#abcdef")
    let hsl = try #require(IconColorChoice.color(from: "hsl(10, 50%, 30%)"))
    let seeded = IconColorChoice.hex(of: hsl)
    #expect(!CustomColorCommit.shouldSave(hex: IconColorChoice.hex(of: hsl), seeded: seeded))
  }
}

@MainActor
@Suite struct EntitySettingTabSelectionTests {
  @Test func aChosenTabDoesNotCarryOverToAnotherEntity() {
    let selection = EntitySettingTabSelection(entityId: "a", tab: "metrics")
    #expect(selection.tab(for: "a") == "metrics")
    #expect(selection.tab(for: "b") == nil)
  }

  @Test func theDefaultTabHasTheLowestOrderNumberOfAllGroups() {
    var tabs = EntitySettingTab.kubernetesCluster
    #expect(EntitySettingTabSelection.defaultTab(of: tabs) == "general")
    tabs.append(
      EntitySettingTab(
        id: "ext", title: "Ext", group: "Extensions", orderNumber: -1, apiVersions: [], kind: "K",
        view: { _ in AnyView(EmptyView()) }))
    #expect(EntitySettingTabSelection.defaultTab(of: tabs) == "ext")
  }

  @Test func aRequestedTabOpensUnlessTheUserChoseOrTheEntityLacksIt() {
    let tabs = EntitySettingTab.kubernetesCluster
    let none = EntitySettingTabSelection()
    #expect(none.resolve(for: "a", requested: "proxy", among: tabs) == "proxy")
    #expect(none.resolve(for: "a", requested: "missing", among: tabs) == "general")
    #expect(none.resolve(for: "a", requested: nil, among: tabs) == "general")
    let chosen = EntitySettingTabSelection(entityId: "a", tab: "metrics")
    #expect(chosen.resolve(for: "a", requested: "proxy", among: tabs) == "metrics")
    #expect(chosen.resolve(for: "b", requested: "proxy", among: tabs) == "proxy")
  }

  @Test func theRouteCarriesATabThatItsPathDoesNot() {
    let route = ShellRoute.entitySettings(entityId: "c1", tab: "proxy")
    #expect(route.path == "/entity/c1/settings")
    #expect(route != .entitySettings(entityId: "c1"))
    #expect(ShellRoute(path: route.path) == .entitySettings(entityId: "c1"))
  }

  @Test func theProviderShowsOnlyTheSettingsRoute() {
    let store = ClusterSettingsStore()
    let actions = ClusterSettingsActions(
      store: store, environment: .stub(), notifications: NotificationStore())
    let provider = ClusterSettingsPageProvider(store: store, actions: actions)
    let model = ShellModel()
    #expect(provider.content(for: .entitySettings(entityId: "a"), model: model) != nil)
    #expect(provider.content(for: .welcome, model: model) == nil)
  }
}
