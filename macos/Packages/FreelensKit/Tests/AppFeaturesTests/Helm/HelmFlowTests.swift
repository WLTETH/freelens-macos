/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation
import KubeKit
import Testing

@testable import AppFeatures

@MainActor
@Suite("Helm flows")
struct HelmFlowTests {
  private let everything = NamespaceFilter(allNamespaces: ["default", "data"], selectedNamespaces: [])

  private func fake() -> FakeHelmAPI {
    let api = FakeHelmAPI()
    api.state.withLock { state in
      state.charts = [HelmChart(name: "nginx", version: "18.2.4", repo: "bitnami")]
      state.versions["bitnami/nginx"] = [
        HelmChart(name: "nginx", version: "18.2.4", repo: "bitnami"),
        HelmChart(name: "nginx", version: "18.3.0", repo: "bitnami"),
        HelmChart(name: "nginx", version: "17.0.0", repo: "bitnami", deprecated: true),
      ]
      state.releases = [
        HelmRelease(name: "web", namespace: "default", chart: "nginx-18.2.4"),
        HelmRelease(name: "db", namespace: "data", chart: "pg-1.0.0"),
      ]
      state.releasesByNamespace["default"] = [HelmRelease(name: "web", namespace: "default", chart: "nginx-18.2.4")]
      state.history = [
        HelmReleaseRevision(revision: 1, status: "superseded", chart: "nginx-18.0.0"),
        HelmReleaseRevision(revision: 2, status: "deployed", chart: "nginx-18.2.4"),
      ]
    }
    return api
  }

  @Test("One request lists all namespaces, and one per namespace otherwise")
  func releasesReload() async {
    let api = fake()
    let model = HelmReleasesModel(clusterId: "c-1", api: api)
    await model.reload(filter: everything)
    #expect(model.releases.map(\.id) == ["default/web", "data/db"])
    #expect(model.hasLoaded)
    #expect(api.state.withLock { $0.calls } == ["releases *"])

    let some = NamespaceFilter(allNamespaces: ["default", "data"], selectedNamespaces: ["default"])
    await model.reload(filter: some)
    #expect(model.releases.map(\.id) == ["default/web"])
    #expect(api.state.withLock { $0.calls.last } == "releases default")
  }

  @Test("A failed list keeps the rows and names the failure")
  func releasesFailure() async {
    let api = fake()
    let model = HelmReleasesModel(clusterId: "c-1", api: api)
    await model.reload(filter: everything)
    api.state.withLock { $0.failure = "boom" }
    await model.reload(filter: everything)
    #expect(model.failures == ["boom"])
    #expect(model.releases.map(\.id) == ["default/web", "data/db"])
  }

  @Test("Removing a release deletes it and lists again")
  func remove() async throws {
    let api = fake()
    let model = HelmReleasesModel(clusterId: "c-1", api: api)
    try await model.remove(HelmRelease(name: "web", namespace: "default"), filter: everything)
    #expect(api.state.withLock { $0.deleted } == ["default/web"])
    #expect(model.hasLoaded)
  }

  @Test("The poll lists again when the fingerprint changes")
  func poll() async {
    let api = fake()
    let model = HelmReleasesModel(clusterId: "c-1", api: api)
    let counter = Counter()
    let task = Task {
      await model.run(filter: { everything }, interval: .milliseconds(10)) { _ in
        ["v\(counter.next())"]
      }
    }
    await waitUntilLoaded { api.state.withLock { $0.calls.count } >= 3 }
    task.cancel()
    #expect(api.state.withLock { $0.calls.count } >= 3)
  }

  @Test("The chart list is alphabetical and the chart is found by repository and name")
  func chartsModel() async {
    let api = fake()
    api.state.withLock { $0.charts.insert(HelmChart(name: "apache", version: "1", repo: "bitnami"), at: 0) }
    let model = HelmChartsModel(api: api)
    await model.reload()
    #expect(model.charts.map(\.name) == ["apache", "nginx"])
    #expect(model.chart(repo: "bitnami", name: "nginx")?.name == "nginx")
    #expect(model.chart(repo: "bitnami", name: "none") == nil)
  }

  @Test("The chart details keep the order of Helm and load the readme of the first version")
  func chartDetails() async {
    let api = fake()
    let model = HelmChartDetailsModel(chart: HelmChart(name: "nginx", version: "18.2.4", repo: "bitnami"), api: api)
    await model.load()
    #expect(model.versions.map(\.version) == ["18.2.4", "18.3.0", "17.0.0"])
    #expect(model.selected?.version == "18.2.4")
    #expect(model.readme == "# nginx 18.2.4")
    #expect(model.title == "Chart: bitnami/nginx")
  }

  @Test("An install sends the chosen version, namespace and name, and reports the release")
  func install() async {
    let api = fake()
    let chart = HelmChart(name: "nginx", version: "18.2.4", repo: "bitnami")
    let model = HelmInstallModel(clusterId: "c-1", chart: chart, namespaces: ["default", "data"], api: api)
    var installed: HelmReleaseUpdate?
    model.onInstalled = { installed = $0 }
    await model.load()
    #expect(model.values == "replicaCount: 18.2.4\n")
    model.namespace = "data"
    model.releaseName = "web"
    model.forceConflicts = true
    await model.install()
    #expect(api.state.withLock { $0.installs } == [
      HelmInstallRequest(
        repo: "bitnami", chart: "nginx", version: "18.2.4", namespace: "data", values: "replicaCount: 18.2.4\n",
        name: "web", forceConflicts: true)
    ])
    #expect(installed?.name == "web")
    guard case .installed = model.phase else {
      Issue.record("The phase is \(model.phase)")
      return
    }
  }

  @Test("An install does not start while the editor has a YAML error")
  func installBlocked() async {
    let api = fake()
    let model = HelmInstallModel(
      clusterId: "c-1", chart: HelmChart(name: "nginx", version: "1", repo: "bitnami"), api: api)
    model.configurationError = "bad"
    await model.install()
    #expect(api.state.withLock { $0.installs.isEmpty })
  }

  @Test("An upgrade offers the versions of the chart and sends the chosen one")
  func upgrade() async {
    let api = fake()
    let release = HelmRelease(name: "web", namespace: "default", chart: "nginx-18.2.4")
    let model = HelmUpgradeModel(clusterId: "c-1", release: release, api: api)
    var upgraded = false
    model.onUpgraded = { _ in upgraded = true }
    await model.load()
    #expect(model.versions.first?.version == "18.3.0")
    #expect(model.title(of: model.versions[0]) == "bitnami/nginx-18.3.0")
    #expect(model.values == "all: true\n")
    await model.upgrade()
    let sent = api.state.withLock { $0.updates }
    #expect(sent.count == 1)
    #expect(sent.first?.version == "18.3.0")
    #expect(sent.first?.repo == "bitnami")
    #expect(upgraded)
  }

  @Test("A rollback offers the revisions and sends the chosen one")
  func rollback() async throws {
    let api = fake()
    let release = HelmRelease(name: "web", namespace: "default", revision: "2", chart: "nginx-18.2.4")
    let model = HelmRollbackModel(clusterId: "c-1", release: release, api: api)
    await model.load()
    #expect(!model.revisions.isEmpty)
    model.selectedRevision = 1
    try await model.rollback()
    #expect(api.state.withLock { $0.rollbacks } == [1])
  }

  private func loadedDetails() throws -> HelmReleaseDetails {
    let sample = try HelmFixtures.sample("release")
    return try #require(HelmReleaseDetails(json: sample.response["response"] ?? .null))
  }

  @Test("Saving values upgrades to the version in use, from the repository that has it")
  func saveValues() async throws {
    let api = fake()
    api.state.withLock { $0.details = try? loadedDetails() }
    let model = HelmReleaseDetailsModel(clusterId: "c-1", name: "web", namespace: "default", api: api)
    await model.load()
    #expect(model.canSave)
    model.values = "replicaCount: 3\n"
    let update = try await model.save()
    #expect(update.name == "web")
    let sent = try #require(api.state.withLock { $0.updates.first })
    #expect(sent.repo == "bitnami")
    #expect(sent.chart == "nginx")
    #expect(sent.version == "18.2.4")
    #expect(sent.values == "replicaCount: 3\n")
  }

  @Test("Save stays off, and saves nothing, when the values of the release did not load")
  func saveBlockedWithoutValues() async throws {
    let api = fake()
    api.state.withLock {
      $0.details = try? loadedDetails()
      $0.failure = "values boom"
      $0.failOnly = ["release-values"]
    }
    let model = HelmReleaseDetailsModel(clusterId: "c-1", name: "web", namespace: "default", api: api)
    #expect(!model.canSave)
    await model.load()
    #expect(!model.canSave)
    #expect(model.valuesError?.contains("values boom") == true)
    await #expect(throws: HelmError.self) { try await model.save() }
    #expect(api.state.withLock { $0.updates.isEmpty })
    api.state.withLock { $0.failure = nil }
    await model.setOnlyUserSuppliedValues(true)
    #expect(model.canSave)
    #expect(model.valuesError == nil)
  }

  @Test("Upgrade stays off when the values of the release did not load")
  func upgradeBlockedWithoutValues() async {
    let api = fake()
    api.state.withLock {
      $0.failure = "values boom"
      $0.failOnly = ["release-values"]
    }
    let release = HelmRelease(name: "web", namespace: "default", chart: "nginx-18.2.4")
    let model = HelmUpgradeModel(clusterId: "c-1", release: release, api: api)
    await model.load()
    #expect(model.selectedVersion != nil)
    #expect(!model.canUpgrade)
    #expect(model.valuesError?.contains("values boom") == true)
    await model.upgrade()
    #expect(api.state.withLock { $0.updates.isEmpty })
  }

  @Test("Install stays off when the values of the chart did not load, and a version that loads turns it on")
  func installBlockedWithoutValues() async {
    let api = fake()
    api.state.withLock {
      $0.failure = "values boom"
      $0.failOnly = ["values "]
    }
    let model = HelmInstallModel(
      clusterId: "c-1", chart: HelmChart(name: "nginx", version: "18.2.4", repo: "bitnami"), api: api)
    #expect(!model.canInstall)
    await model.load()
    #expect(!model.canInstall)
    #expect(model.valuesError?.contains("values boom") == true)
    await model.install()
    #expect(api.state.withLock { $0.installs.isEmpty })
    api.state.withLock { $0.failure = nil }
    await model.select(version: "18.3.0")
    #expect(model.canInstall)
    #expect(model.valuesError == nil)
  }

  @Test("Toggling the user-supplied values during a save does not change what the save sends")
  func toggleDuringSave() async throws {
    let api = fake()
    api.state.withLock {
      $0.details = try? loadedDetails()
      $0.updateDelay = .milliseconds(300)
    }
    let model = HelmReleaseDetailsModel(clusterId: "c-1", name: "web", namespace: "default", api: api)
    await model.load()
    model.values = "typed: true\n"
    let saving = Task { try await model.save() }
    await waitUntilLoaded { model.isSaving }
    await model.setOnlyUserSuppliedValues(true)
    #expect(!model.onlyUserSuppliedValues)
    _ = try await saving.value
    #expect(api.state.withLock { $0.updates.first?.values } == "typed: true\n")
  }

  @Test("A failed second load of an upgrade does not leave the first values to upgrade with")
  func upgradeSecondLoadFails() async {
    let api = fake()
    let release = HelmRelease(name: "web", namespace: "default", chart: "nginx-18.2.4")
    let model = HelmUpgradeModel(clusterId: "c-1", release: release, api: api)
    await model.load()
    #expect(model.canUpgrade)
    api.state.withLock {
      $0.failure = "values boom"
      $0.failOnly = ["release-values"]
    }
    await model.load()
    #expect(!model.canUpgrade)
    #expect(model.valuesState.error?.contains("values boom") == true)
    await model.upgrade()
    #expect(api.state.withLock { $0.updates.isEmpty })
  }

  @Test("A load that finishes after a newer one does not replace its values")
  func staleLoad() async {
    let api = fake()
    let release = HelmRelease(name: "web", namespace: "default", chart: "nginx-18.2.4")
    let model = HelmReleaseDetailsModel(clusterId: "c-1", name: release.name, namespace: release.namespace, api: api)
    api.state.withLock {
      $0.scripts = [
        FakeHelmAPI.Script(delay: .milliseconds(300), text: "old: true\n"),
        FakeHelmAPI.Script(delay: .zero, text: "new: true\n"),
      ]
    }
    let first = Task { await model.loadValues() }
    await waitUntilLoaded { api.state.withLock { $0.calls.count } >= 1 }
    await model.setOnlyUserSuppliedValues(true)
    await first.value
    #expect(model.values == "new: true\n")
    #expect(model.hasLoadedValues)
  }

  @Test("A stale load of the install does not replace the values of the version chosen later")
  func staleInstallLoad() async {
    let api = fake()
    let model = HelmInstallModel(
      clusterId: "c-1", chart: HelmChart(name: "nginx", version: "1.0.0", repo: "bitnami"), api: api)
    api.state.withLock {
      $0.scripts = [
        FakeHelmAPI.Script(delay: .milliseconds(300), text: "v1: true\n"),
        FakeHelmAPI.Script(delay: .zero, text: "v2: true\n"),
      ]
    }
    let first = Task { await model.load() }
    await waitUntilLoaded { api.state.withLock { $0.calls.count } >= 1 }
    await model.select(version: "2.0.0")
    await first.value
    #expect(model.values == "v2: true\n")
    await model.install()
    #expect(api.state.withLock { $0.installs.first?.version } == "2.0.0")
    #expect(api.state.withLock { $0.installs.first?.values } == "v2: true\n")
  }

  @Test("A release that is switched to during a load keeps its own values")
  func switchOfRelease() async throws {
    let api = fake()
    api.state.withLock {
      $0.details = try? loadedDetails()
      $0.scripts = [
        FakeHelmAPI.Script(delay: .milliseconds(300), text: "first: true\n"),
        FakeHelmAPI.Script(delay: .zero, text: "second: true\n"),
      ]
    }
    let first = HelmReleaseDetailsModel(clusterId: "c-1", name: "web", namespace: "default", api: api)
    let slow = Task { await first.load() }
    await waitUntilLoaded { api.state.withLock { $0.calls.count } >= 1 }
    let second = HelmReleaseDetailsModel(clusterId: "c-1", name: "web", namespace: "other", api: api)
    await second.load()
    await slow.value
    #expect(second.values == "second: true\n")
    #expect(first.values == "first: true\n")
    _ = try await second.save()
    #expect(api.state.withLock { $0.updates.last?.values } == "second: true\n")
  }

  @Test("Text a user clears on purpose after a good load still saves, installs and upgrades")
  func clearedText() async throws {
    let api = fake()
    api.state.withLock { $0.details = try? loadedDetails() }
    let details = HelmReleaseDetailsModel(clusterId: "c-1", name: "web", namespace: "default", api: api)
    await details.load()
    details.values = ""
    #expect(details.canSave)
    _ = try await details.save()
    #expect(api.state.withLock { $0.updates.last?.values } == "")

    let install = HelmInstallModel(
      clusterId: "c-1", chart: HelmChart(name: "nginx", version: "1.0.0", repo: "bitnami"), api: api)
    await install.load()
    install.values = ""
    await install.install()
    #expect(api.state.withLock { $0.installs.last?.values } == "")

    let upgrade = HelmUpgradeModel(
      clusterId: "c-1", release: HelmRelease(name: "web", namespace: "default", chart: "nginx-18.2.4"), api: api)
    await upgrade.load()
    upgrade.values = ""
    await upgrade.upgrade()
    #expect(api.state.withLock { $0.updates.last?.values } == "")
  }

  @Test("Typing does nothing while the values are not loaded")
  func typingWithoutValues() {
    let model = HelmReleaseDetailsModel(clusterId: "c-1", name: "web", namespace: "default", api: fake())
    model.values = "typed: true\n"
    #expect(model.values == "")
    #expect(model.valuesState == .loading)
  }

  @Test("A rollback lists the releases again")
  func rollbackReloads() async throws {
    let api = fake()
    let release = HelmRelease(name: "web", namespace: "default", revision: "2", chart: "nginx-18.2.4")
    let model = HelmRollbackModel(clusterId: "c-1", release: release, api: api)
    var reloaded = false
    model.onRolledBack = {
      // The rollback is done when the list loads again.
      reloaded = api.state.withLock { $0.rollbacks == [1] }
    }
    await model.load()
    model.selectedRevision = 1
    try await model.rollback()
    #expect(reloaded)
  }

  @Test("The poll reads the fingerprint before the first list")
  func pollReadsFingerprintFirst() async {
    let api = fake()
    let model = HelmReleasesModel(clusterId: "c-1", api: api)
    let seen = Counter()
    let first = FirstCall()
    let task = Task {
      await model.run(filter: { self.everything }, interval: .milliseconds(10)) { _ in
        first.record(listedAlready: !api.state.withLock { $0.calls.isEmpty })
        return ["v\(seen.next())"]
      }
    }
    await waitUntilLoaded { model.hasLoaded }
    task.cancel()
    #expect(first.listedAlready == false)
  }

  @Test("The remove question names the release")
  func removeMessages() {
    #expect(String(HelmReleasesPage.removeOneMessage("web").characters) == "Remove Helm Release web?")
    #expect(
      String(HelmReleasesPage.removeMessage(for: ["a", "b"]).characters)
        == "Remove a, b?\nNote: StatefulSet Volumes won't be deleted automatically")
  }

  @Test("Statuses have the tone of the Electron styles")
  func tones() {
    #expect(HelmReleasesPage.tone(of: "deployed") == .success)
    #expect(HelmReleasesPage.tone(of: "failed") == .error)
    #expect(HelmReleasesPage.tone(of: "superseded") == nil)
  }
}

private final class Counter: @unchecked Sendable {
  private let value = NSLock()
  private var count = 0
  func next() -> Int {
    value.lock()
    defer { value.unlock() }
    count += 1
    return count
  }
}

private final class FirstCall: @unchecked Sendable {
  private let lock = NSLock()
  private var value: Bool?
  func record(listedAlready: Bool) {
    lock.lock()
    defer { lock.unlock() }
    if value == nil { value = listedAlready }
  }
  var listedAlready: Bool? {
    lock.lock()
    defer { lock.unlock() }
    return value
  }
}

@MainActor
@Suite struct HelmEditorViewTests {
  @Test("A view that shows again keeps what the user typed")
  func loadKeepsEdits() async {
    let api = FakeHelmAPI()
    let install = HelmInstallModel(
      clusterId: "c-1", chart: HelmChart(name: "nginx", version: "1.0.0", repo: "bitnami"), api: api)
    await install.load()
    install.values = "mine: true\n"
    await install.load()
    #expect(install.values == "mine: true\n")

    let upgrade = HelmUpgradeModel(
      clusterId: "c-1", release: HelmRelease(name: "web", namespace: "default", chart: "nginx-18.2.4"), api: api)
    await upgrade.load()
    upgrade.values = "mine: true\n"
    await upgrade.loadOnce()
    #expect(upgrade.values == "mine: true\n")
  }

  @Test("The values of an earlier run replace those of the chart once")
  func restoredValues() async {
    let api = FakeHelmAPI()
    let install = HelmInstallModel(
      clusterId: "c-1", chart: HelmChart(name: "nginx", version: "1.0.0", repo: "bitnami"), api: api)
    install.restoredValues = "earlier: true\n"
    #expect(InstallChartData(install).values == "earlier: true\n")
    await install.load()
    #expect(install.values == "earlier: true\n")
    await install.select(version: "2.0.0")
    #expect(install.values != "earlier: true\n")
  }
}
