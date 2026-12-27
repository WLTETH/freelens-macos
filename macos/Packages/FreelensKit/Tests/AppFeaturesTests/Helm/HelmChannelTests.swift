/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation
import Testing

@testable import AppFeatures
@testable import SidecarClient

/// `HelmSidecarAPI` against the sample frames of `macos/contract/fixtures/helm/`: it must send the
/// request of the sample and read its response.
@Suite("Helm channels")
struct HelmChannelTests {
  private func api(_ sample: HelmFixtures.Sample) -> (HelmSidecarAPI, FakeMessaging) {
    let messaging = FakeMessaging()
    messaging.answer("\(sample.channel) ", with: sample.response)
    return (HelmSidecarAPI(messaging: messaging), messaging)
  }

  private func request(of messaging: FakeMessaging, _ channel: String) -> JSONValue? {
    messaging.state.withLock { $0.requests.first { $0.channel == channel }?.payload }
  }

  @Test("Every fixture names a channel of the contract")
  func fixturesExist() {
    #expect(HelmFixtures.names.count >= 13)
  }

  @Test("charts")
  func charts() async throws {
    let sample = try HelmFixtures.sample("charts")
    let (api, messaging) = api(sample)
    let charts = try await api.charts()
    #expect(charts.contains { $0.fullName == "bitnami/nginx" })
    #expect(request(of: messaging, sample.channel) == sample.request)
  }

  @Test("chart versions, readme and values")
  func chartDetails() async throws {
    let versions = try HelmFixtures.sample("chart-versions")
    let (versionsAPI, versionsMessaging) = api(versions)
    let list = try await versionsAPI.versions(
      repo: versions.request["repo"]?.stringValue ?? "", chart: versions.request["chart"]?.stringValue ?? "")
    #expect(list.count >= 2)
    #expect(request(of: versionsMessaging, versions.channel) == versions.request)

    let readme = try HelmFixtures.sample("chart-readme")
    let (readmeAPI, readmeMessaging) = api(readme)
    let text = try await readmeAPI.readme(
      repo: readme.request["repo"]?.stringValue ?? "", chart: readme.request["chart"]?.stringValue ?? "",
      version: readme.request["version"]?.stringValue)
    #expect(!text.isEmpty)
    #expect(request(of: readmeMessaging, readme.channel) == readme.request)

    let values = try HelmFixtures.sample("chart-values")
    let (valuesAPI, valuesMessaging) = api(values)
    let yaml = try await valuesAPI.values(
      repo: values.request["repo"]?.stringValue ?? "", chart: values.request["chart"]?.stringValue ?? "",
      version: values.request["version"]?.stringValue)
    #expect(!yaml.isEmpty)
    #expect(request(of: valuesMessaging, values.channel) == values.request)
  }

  @Test("releases and one release")
  func releases() async throws {
    let list = try HelmFixtures.sample("releases")
    let (listAPI, listMessaging) = api(list)
    let rows = try await listAPI.releases(clusterId: "c-1", namespace: nil)
    #expect(rows.count == 2)
    #expect(request(of: listMessaging, list.channel) == list.request)

    let one = try HelmFixtures.sample("release")
    let (oneAPI, oneMessaging) = api(one)
    let details = try await oneAPI.release(clusterId: "c-1", name: "web", namespace: "default")
    #expect(details.release.name == "web")
    #expect(request(of: oneMessaging, one.channel) == one.request)
  }

  @Test("history and values of a release")
  func releaseHistory() async throws {
    let history = try HelmFixtures.sample("release-history")
    let (historyAPI, historyMessaging) = api(history)
    let revisions = try await historyAPI.history(
      clusterId: history.request["clusterId"]?.stringValue ?? "", name: history.request["name"]?.stringValue ?? "",
      namespace: history.request["namespace"]?.stringValue ?? "")
    #expect(!revisions.isEmpty)
    #expect(request(of: historyMessaging, history.channel) == history.request)

    let values = try HelmFixtures.sample("release-values")
    let (valuesAPI, valuesMessaging) = api(values)
    let yaml = try await valuesAPI.releaseValues(
      clusterId: values.request["clusterId"]?.stringValue ?? "", name: values.request["name"]?.stringValue ?? "",
      namespace: values.request["namespace"]?.stringValue ?? "", all: values.request["all"] == .bool(true))
    #expect(!yaml.isEmpty)
    #expect(request(of: valuesMessaging, values.channel) == values.request)
  }

  @Test("install, update, rollback and delete send the request of their fixture")
  func changes() async throws {
    let install = try HelmFixtures.sample("install")
    let (installAPI, installMessaging) = api(install)
    let installed = try await installAPI.install(
      clusterId: "c-1",
      request: HelmInstallRequest(
        repo: "bitnami", chart: "nginx", version: "18.2.4", namespace: "default", values: "replicaCount: 1\n",
        name: "web", forceConflicts: false))
    #expect(installed.name == "web")
    #expect(request(of: installMessaging, install.channel) == install.request)

    let update = try HelmFixtures.sample("update")
    let (updateAPI, updateMessaging) = api(update)
    _ = try await updateAPI.update(
      clusterId: update.request["clusterId"]?.stringValue ?? "",
      request: HelmUpdateRequest(
        name: update.request["name"]?.stringValue ?? "", namespace: update.request["namespace"]?.stringValue ?? "",
        repo: "bitnami", chart: "nginx", version: update.request["version"]?.stringValue ?? "",
        values: update.request["values"]?.stringValue ?? "",
        forceConflicts: update.request["forceConflicts"] == .bool(true)))
    #expect(request(of: updateMessaging, update.channel) == update.request)

    let rollback = try HelmFixtures.sample("rollback")
    let (rollbackAPI, rollbackMessaging) = api(rollback)
    try await rollbackAPI.rollback(
      clusterId: rollback.request["clusterId"]?.stringValue ?? "", name: rollback.request["name"]?.stringValue ?? "",
      namespace: rollback.request["namespace"]?.stringValue ?? "", revision: rollback.request["revision"]?.intValue ?? 0)
    #expect(request(of: rollbackMessaging, rollback.channel) == rollback.request)

    let delete = try HelmFixtures.sample("delete")
    let (deleteAPI, deleteMessaging) = api(delete)
    try await deleteAPI.delete(
      clusterId: delete.request["clusterId"]?.stringValue ?? "", name: delete.request["name"]?.stringValue ?? "",
      namespace: delete.request["namespace"]?.stringValue ?? "")
    #expect(request(of: deleteMessaging, delete.channel) == delete.request)
  }

  @Test("A failure carries the text of Helm")
  func failure() async throws {
    let sample = try HelmFixtures.sample("failure")
    let messaging = FakeMessaging()
    messaging.answer("\(HelmChannels.delete) ", with: sample.response)
    let api = HelmSidecarAPI(messaging: messaging)
    do {
      try await api.delete(clusterId: "c-1", name: "web", namespace: "default")
      Issue.record("The delete did not fail")
    } catch let error as HelmError {
      #expect(!error.message.isEmpty)
      #expect(error.message == HelmSidecarAPI.text(of: sample.response["error"]))
      #expect(error.message != "no answer")
    }
  }
}
