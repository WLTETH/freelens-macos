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
@Suite struct ConfigMapEditTests {
  @Test func showsTheDataInTheOrderOfTheObject() {
    let model = ConfigMapDataModel(data: ConfigFixtures.configMap().data)
    #expect(model.keys == ["a", "b"])
    #expect(model.values == ["a": "1", "b": "two"])
  }

  @Test func keepsTheEditsWhenOnlyTheMetadataChanged() {
    let map = ConfigFixtures.configMap()
    let model = ConfigMapDataModel(data: map.data)
    model.edit("a", to: "edited")
    var relabelled = map
    relabelled.metadata.labels = ["app": "other"]
    model.update(data: relabelled.data)
    #expect(model.values["a"] == "edited")
  }

  @Test func showsTheNewestDataWhenTheDataChanged() {
    let map = ConfigFixtures.configMap()
    let model = ConfigMapDataModel(data: map.data)
    model.edit("a", to: "edited")
    model.update(data: ["a": "changed", "c": "new"])
    #expect(model.keys == ["a", "c"])
    #expect(model.values["a"] == "changed")
  }

  @Test func savesTheWholeObjectWithTheEditedData() async throws {
    let transport = EchoTransport()
    let store = NotificationStore()
    let context = ConfigFixtures.context(transport: transport)
    let map = ConfigFixtures.configMap()
    let model = ConfigMapDataModel(data: map.data)
    model.edit("b", to: "line 1\nline 2")
    await model.save(map, client: context.session.client, notifications: store)

    let request = try #require(transport.requests.first { $0.method == "PUT" })
    #expect(request.path.hasSuffix("/api/v1/namespaces/default/configmaps/settings"))
    let body = try JSONValue.parse(try #require(request.body))
    #expect(body["data"] == ["a": "1", "b": "line 1\nline 2"])
    // The rest of the object goes with the data, as `{ ...configMap, data }`.
    #expect(body["binaryData"] == ["bin": "AAEC"])
    #expect(body["metadata"]?["resourceVersion"] == "7")
    #expect(!model.isSaving)
    #expect(store.notifications.map(\.status) == [.ok])
    #expect(String(store.notifications[0].message.characters) == "ConfigMap settings successfully updated.")
  }

  @Test func showsTheErrorWhenTheSaveFails() async {
    let context = ConfigFixtures.context(transport: EchoTransport(failure: "the object has been modified"))
    let store = NotificationStore()
    let map = ConfigFixtures.configMap()
    let model = ConfigMapDataModel(data: map.data)
    await model.save(map, client: context.session.client, notifications: store)
    #expect(store.notifications.map(\.status) == [.error])
    #expect(String(store.notifications[0].message.characters).hasPrefix("Failed to save config map: "))
    #expect(String(store.notifications[0].message.characters).contains("the object has been modified"))
  }
}

@MainActor
@Suite struct SecretEditTests {
  @Test func hidesTheValuesAsStoredAtFirst() {
    let model = SecretDataModel(data: ConfigFixtures.secret().data)
    #expect(model.keys == ["pass", "user"])
    #expect(model.displayValue("user") == "YWRtaW4=")
    #expect(model.canToggle("user"))
    #expect(!model.isRevealed("user"))
  }

  @Test func revealsTheDecodedValueAndHidesItAgain() {
    let model = SecretDataModel(data: ConfigFixtures.secret().data)
    model.toggle("user")
    #expect(model.isRevealed("user"))
    #expect(model.displayValue("user") == "admin")
    #expect(model.displayValue("pass") == "czNjcjN0")
    model.toggle("user")
    #expect(model.displayValue("user") == "YWRtaW4=")
  }

  @Test func encodesAnEditOfARevealedValueAndKeepsTheTextOfAHiddenOne() {
    let model = SecretDataModel(data: ConfigFixtures.secret().data)
    model.toggle("user")
    model.edit("user", to: "root")
    #expect(model.values["user"] == "cm9vdA==")
    model.edit("pass", to: "bmV3")
    #expect(model.values["pass"] == "bmV3")
  }

  @Test func offersNoToggleForAnEmptyValueOrOneThatDoesNotDecode() {
    let model = SecretDataModel(data: ["empty": "", "bad": "not base64!", "binary": "gP8="])
    #expect(!model.canToggle("empty"))
    #expect(!model.canToggle("bad"))
    // The bytes are not UTF-8, so the value cannot show as text.
    #expect(!model.canToggle("binary"))
    model.toggle("bad")
    #expect(!model.isRevealed("bad"))
    #expect(model.displayValue("bad") == "not base64!")
  }

  @Test func copiesTheDecodedValueWhetherOrNotItIsShown() {
    let model = SecretDataModel(data: ["user": "YWRtaW4=", "bad": "not base64!"])
    #expect(model.valueToCopy("user") == "admin")
    model.toggle("user")
    #expect(model.valueToCopy("user") == "admin")
    #expect(model.valueToCopy("bad") == "not base64!")
  }

  @Test func hidesTheValuesAgainWhenTheDataChanged() {
    let secret = ConfigFixtures.secret()
    let model = SecretDataModel(data: secret.data)
    model.toggle("user")
    var relabelled = secret
    relabelled.metadata.labels = ["app": "other"]
    model.update(data: relabelled.data)
    #expect(model.isRevealed("user"))
    model.update(data: ["user": "cm9vdA=="])
    #expect(!model.isRevealed("user"))
    #expect(model.keys == ["user"])
  }

  @Test func savesTheEditedValuesAsBase64() async throws {
    let transport = EchoTransport()
    let store = NotificationStore()
    let context = ConfigFixtures.context(transport: transport)
    let secret = ConfigFixtures.secret()
    let model = SecretDataModel(data: secret.data)
    model.toggle("user")
    model.edit("user", to: "root")
    await model.save(secret, client: context.session.client, notifications: store)

    let request = try #require(transport.requests.first { $0.method == "PUT" })
    #expect(request.path.hasSuffix("/api/v1/namespaces/default/secrets/creds"))
    let body = try JSONValue.parse(try #require(request.body))
    #expect(body["data"] == ["user": "cm9vdA==", "pass": "czNjcjN0"])
    #expect(body["type"] == "Opaque")
    #expect(store.notifications.map(\.status) == [.ok])
    #expect(String(store.notifications[0].message.characters) == "Secret successfully updated.")
  }

  @Test func showsTheErrorWhenTheSaveFails() async {
    let context = ConfigFixtures.context(transport: EchoTransport(failure: "conflict"))
    let store = NotificationStore()
    let secret = ConfigFixtures.secret()
    await SecretDataModel(data: secret.data).save(secret, client: context.session.client, notifications: store)
    #expect(store.notifications.map(\.status) == [.error])
    #expect(String(store.notifications[0].message.characters).contains("conflict"))
  }
}

@MainActor
@Suite struct ConfigMenuTests {
  @Test func theMenuOffersTheElectronItemsForSecretsAndConfigMaps() {
    let context = ConfigFixtures.context()
    #expect(
      SecretsResources.kind.menu(for: ConfigFixtures.secret(), context: context).map(\.id)
        == ["delete-kube-object-delete"])
    var edited: ResourceObjectRef?
    context.actions.edit = { edited = $0 }
    let items = ConfigMapsResources.kind.menu(for: ConfigFixtures.configMap(), context: context)
    #expect(items.map(\.id) == ["edit-kube-object", "delete-kube-object-delete"])
    items[0].action()
    #expect(edited?.kind == "ConfigMap")
    #expect(edited?.selfLink == "/api/v1/namespaces/default/configmaps/settings")
  }
}

@MainActor
@Suite struct AddSecretTests {
  @Test func startsWithAnOpaqueSecretInDefault() {
    let model = AddSecretModel()
    #expect(model.namespace == "default")
    #expect(model.type == "Opaque")
    #expect(AddSecretModel.types.map(\.label) == ["Opaque", "ServiceAccountToken"])
    #expect(AddSecretModel.Section.allCases.allSatisfy { model.fields($0).isEmpty })
    #expect(!model.canCreate)
  }

  @Test func theServiceAccountTokenNeedsItsTwoAnnotations() {
    let model = AddSecretModel()
    model.type = SecretType.serviceAccountToken
    let annotations = model.fields(.annotations)
    #expect(annotations.map(\.key) == ["kubernetes.io/service-account.name", "kubernetes.io/service-account.uid"])
    #expect(annotations.allSatisfy { $0.isRequired })
    model.name = "token"
    #expect(!model.canCreate)
    for field in annotations { model.setField(.annotations, id: field.id, value: "x") }
    #expect(model.canCreate)
    // A required field keeps its name and cannot be removed.
    model.setField(.annotations, id: annotations[0].id, key: "other")
    model.removeField(.annotations, id: annotations[0].id)
    #expect(model.fields(.annotations).map(\.key) == annotations.map(\.key))
  }

  @Test func validatesTheNameAsASystemName() {
    #expect(AddSecretModel.isSystemName("my-secret.v1"))
    #expect(!AddSecretModel.isSystemName("My-Secret"))
    #expect(!AddSecretModel.isSystemName("-bad"))
    #expect(!AddSecretModel.isSystemName(""))
    let model = AddSecretModel()
    model.name = "Bad Name"
    #expect(!model.canCreate)
    model.name = "good"
    #expect(model.canCreate)
  }

  @Test func addsAndRemovesFieldsPerType() {
    let model = AddSecretModel()
    model.addField(.data)
    model.addField(.labels)
    let field = model.fields(.data)[0]
    model.setField(.data, id: field.id, key: "k", value: "v")
    #expect(model.fields(.data).map(\.key) == ["k"])
    model.type = SecretType.serviceAccountToken
    #expect(model.fields(.data).isEmpty)
    model.type = SecretType.opaque
    #expect(model.fields(.data).map(\.value) == ["v"])
    model.removeField(.data, id: field.id)
    #expect(model.fields(.data).isEmpty)
    #expect(model.fields(.labels).count == 1)
  }

  @Test func resetClearsTheNameAndTheFields() {
    let model = AddSecretModel()
    model.name = "x"
    model.addField(.data)
    model.reset()
    #expect(model.name.isEmpty)
    #expect(model.fields(.data).isEmpty)
  }

  @Test func createsTheSecretWithBase64DataAndShowsItsDetails() async throws {
    let transport = EchoTransport()
    let context = ConfigFixtures.context(transport: transport)
    let model = AddSecretModel()
    model.name = "new-secret"
    model.namespace = "kube-system"
    model.addField(.data)
    model.addField(.data)
    model.addField(.labels)
    model.addField(.annotations)
    let data = model.fields(.data)
    model.setField(.data, id: data[0].id, key: "password", value: "s3cr3t")
    model.setField(.data, id: data[1].id, key: "ignored", value: "")
    model.setField(.labels, id: model.fields(.labels)[0].id, key: "team", value: "a")
    model.setField(.annotations, id: model.fields(.annotations)[0].id, key: "note", value: "hi")

    #expect(await model.create(context: context))
    let request = try #require(transport.requests.first { $0.method == "POST" })
    #expect(request.path.hasSuffix("/api/v1/namespaces/kube-system/secrets"))
    let body = try JSONValue.parse(try #require(request.body))
    #expect(body["type"] == "Opaque")
    #expect(body["kind"] == "Secret")
    #expect(body["data"] == ["password": "czNjcjN0"])
    #expect(body["metadata"]?["name"] == "new-secret")
    #expect(body["metadata"]?["namespace"] == "kube-system")
    #expect(body["metadata"]?["labels"] == ["team": "a"])
    #expect(body["metadata"]?["annotations"] == ["note": "hi"])
    #expect(context.session.detailsLink == "/api/v1/namespaces/kube-system/secrets/new-secret")
  }

  @Test func showsTheErrorAndKeepsTheDialogWhenTheCreateFails() async {
    let store = NotificationStore()
    let context = ConfigFixtures.context(transport: EchoTransport(failure: "already exists"), notifications: store)
    let model = AddSecretModel()
    model.name = "dup"
    #expect(await model.create(context: context) == false)
    #expect(store.notifications.map(\.status) == [.error])
    #expect(String(store.notifications[0].message.characters).contains("already exists"))
    #expect(context.session.detailsLink == nil)
  }
}

@MainActor
@Suite struct AddQuotaTests {
  @Test func offersTheQuotasOfTheElectronDialog() {
    #expect(AddQuotaModel.quotaNames.count == 18)
    #expect(AddQuotaModel.quotaNames.first == "limits.cpu")
    #expect(AddQuotaModel.quotaNames.last == "count/deployments.extensions")
  }

  @Test func setsAQuotaFromTheSelectionAndTheInput() {
    let model = AddQuotaModel()
    model.setQuota()
    #expect(model.entries.isEmpty)
    model.selectedQuota = "requests.cpu"
    model.setInput("500m")
    #expect(!model.isSet)
    model.setQuota()
    #expect(model.input.isEmpty)
    #expect(model.isSet)
    model.selectedQuota = "limits.memory"
    model.setInput("1Gi")
    model.setQuota()
    // The entries follow the order of the quotas, not the order they were set in.
    #expect(model.entries.map(\.name) == ["limits.memory", "requests.cpu"])
    model.clear("requests.cpu")
    #expect(model.entries.map(\.name) == ["limits.memory"])
  }

  @Test func lowercasesTheNameAndLimitsTheValue() {
    let model = AddQuotaModel()
    model.setName("My-Quota")
    #expect(model.name == "my-quota")
    model.setInput("12345678901234")
    #expect(model.input == "1234567890")
  }

  @Test func needsAValidNameAndNamespace() {
    let model = AddQuotaModel()
    #expect(!model.canCreate)
    model.setName("q")
    #expect(model.canCreate)
    model.namespace = ""
    #expect(!model.canCreate)
  }

  @Test func createsTheQuotaWithTheHardValues() async throws {
    let transport = EchoTransport()
    let context = ConfigFixtures.context(transport: transport)
    let model = AddQuotaModel()
    model.setName("compute")
    model.namespace = "team"
    model.selectedQuota = "count/pods"
    model.setInput("10")
    model.setQuota()
    #expect(await model.create(context: context))
    let request = try #require(transport.requests.first { $0.method == "POST" })
    #expect(request.path.hasSuffix("/api/v1/namespaces/team/resourcequotas"))
    let body = try JSONValue.parse(try #require(request.body))
    #expect(body["spec"] == ["hard": ["count/pods": "10"]])
    #expect(body["metadata"]?["name"] == "compute")
  }

  @Test func showsTheErrorWhenTheCreateFails() async {
    let store = NotificationStore()
    let context = ConfigFixtures.context(transport: EchoTransport(failure: "forbidden"), notifications: store)
    let model = AddQuotaModel()
    model.setName("q")
    #expect(await model.create(context: context) == false)
    #expect(store.notifications.map(\.status) == [.error])
  }
}
