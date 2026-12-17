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

@Suite struct BindingLogicTests {
  typealias F = AccessFixtures

  @Test func removesTheSelectedSubjectsAndKeepsTheOrder() {
    let subjects = F.subjects(F.sampleSubjects)
    let removed: Set<SubjectKey> = [SubjectKey(subjects[1])]
    #expect(BindingLogic.remaining(subjects, removing: removed).map(\.name) == ["ann", "builder"])
    #expect(BindingLogic.remaining(subjects, removing: []).count == 3)
  }

  @Test func tellsAServiceAccountOfOneNamespaceFromTheSameNameInAnother() {
    let subjects = F.subjects(
      #"[{"kind":"ServiceAccount","name":"a","namespace":"x"},{"kind":"ServiceAccount","name":"a","namespace":"y"}]"#)
    let remaining = BindingLogic.remaining(subjects, removing: [SubjectKey(subjects[0])])
    #expect(remaining.map { $0.namespace } == ["y"])
  }

  @Test func buildsTheSubjectsAsAccountsThenUsersThenGroups() throws {
    let built = try BindingLogic.subjects(
      accounts: [AccountKey(name: "builder", namespace: "ci")], users: ["ann", "bob"], groups: ["devs"])
    #expect(
      built == [
        ["name": "builder", "kind": "ServiceAccount", "namespace": "ci"], ["name": "ann", "kind": "User"],
        ["name": "bob", "kind": "User"], ["name": "devs", "kind": "Group"],
      ])
  }

  @Test func keepsTheFieldsOfASubjectThatTheBindingHas() throws {
    let existing = F.subjects(F.sampleSubjects)
    let built = try BindingLogic.subjects(
      accounts: [AccountKey(name: "builder", namespace: "ci")], users: ["ann", "new"], groups: [],
      existing: existing)
    #expect(built[1]["apiGroup"] == "rbac.authorization.k8s.io")
    #expect(built[2]["apiGroup"] == nil)
  }

  @Test func writesTheSubjectsAsAMergePatchAndTheCreateBodyWithTheRoleReference() throws {
    let subjects: [JSONValue] = [["name": "ann", "kind": "User"]]
    #expect(try JSONValue.parse(BindingLogic.subjectsPatch(subjects)) == ["subjects": [["name": "ann", "kind": "User"]]])
    #expect(
      try JSONValue.parse(BindingLogic.createBody(subjects: subjects, roleName: "reader", roleKind: "Role"))
        == ["subjects": [["name": "ann", "kind": "User"]], "roleRef": ["name": "reader", "kind": "Role"]])
  }

  @Test func suggestsTheNameOfTheRoleWhileTheNameIsNotTyped() {
    #expect(BindingLogic.suggestedName(current: "", previousRole: nil, newRole: "reader") == "reader")
    #expect(BindingLogic.suggestedName(current: "reader", previousRole: "reader", newRole: "admin") == "admin")
    #expect(BindingLogic.suggestedName(current: "mine", previousRole: "reader", newRole: "admin") == "mine")
    #expect(BindingLogic.suggestedName(current: "mine", previousRole: "reader", newRole: nil) == "")
  }

  @Test func splitsAndJoinsTheNames() {
    let parts = BindingLogic.split(F.subjects(F.sampleSubjects))
    #expect(parts.users == ["ann"] && parts.groups == ["devs"])
    #expect(parts.accounts == [AccountKey(name: "builder", namespace: "ci")])
    #expect(BindingLogic.names(from: " a, b ,, c ") == ["a", "b", "c"])
  }

  @Test func linksTheRoleByItsKind() {
    let role = BindingDisplay.roleLink(of: F.roleBinding())
    #expect(role?.plural == "roles" && role?.namespace == "default")
    let cluster = BindingDisplay.roleLink(of: F.roleBinding(roleKind: "ClusterRole", roleName: "admin"))
    #expect(cluster?.plural == "clusterroles" && cluster?.namespace == nil)
    #expect(BindingDisplay.roleLink(of: F.clusterRoleBinding())?.name == "admin")
  }
}

@MainActor
@Suite struct BindingWriteTests {
  typealias F = AccessFixtures

  func context(_ transport: ScriptedTransport) -> ResourceContext {
    ResourceKitFixtures.context(session: ResourceKitFixtures.session(transport: transport), page: "/role-bindings")
  }

  func echo() -> ScriptedTransport {
    ScriptedTransport { request in
      (200, request.method == "GET" ? #"{"metadata":{}}"# : #"{"metadata":{"name":"rb","namespace":"default"}}"#)
    }
  }

  @Test func removesSubjectsWithAMergePatchSoThatLabelsStay() async throws {
    let transport = echo()
    let binding = F.roleBinding()
    let kept = BindingLogic.remaining(binding.subjects ?? [], removing: [SubjectKey(binding.subjects![0])])
    try await BindingWrites.updateSubjects(
      binding, subjects: kept.map { try BindingLogic.json($0) }, context: context(transport))
    let patch = try #require(transport.writes.first)
    #expect(patch.method == "PATCH")
    #expect(patch.path.hasSuffix("/rolebindings/rb"))
    #expect(patch.headers["Content-Type"] == "application/merge-patch+json")
    let body = try JSONValue.parse(try #require(patch.body))
    #expect(body["metadata"] == nil && body["roleRef"] == nil)
    #expect(body["subjects"]?.arrayValue?.count == 2)
  }

  @Test func createsABindingWithTheSubjectsAndTheRoleReference() async throws {
    let transport = echo()
    let context = context(transport)
    let model = BindingDialogModel<RoleBinding>(editing: nil)
    #expect(!model.canSave)
    model.choose(RoleChoice(kind: "ClusterRole", name: "admin", namespace: nil))
    model.userInput = "ann, bob"
    model.addUsers()
    model.namespace = "team"
    #expect(model.canSave)
    #expect(model.name == "admin")
    #expect(await model.save(context: context))

    let post = try #require(transport.writes.first)
    #expect(post.method == "POST")
    #expect(post.path.hasSuffix("/namespaces/team/rolebindings"))
    let body = try JSONValue.parse(try #require(post.body))
    #expect(body["metadata"]?["name"] == "admin")
    #expect(body["roleRef"] == ["name": "admin", "kind": "ClusterRole"])
    #expect(body["subjects"] == [["name": "ann", "kind": "User"], ["name": "bob", "kind": "User"]])
  }

  @Test func createsAClusterRoleBindingWithoutANamespace() async throws {
    let transport = ScriptedTransport { _ in (200, #"{"metadata":{"name":"crb"}}"#) }
    let model = BindingDialogModel<ClusterRoleBinding>(editing: nil)
    model.choose(RoleChoice(kind: "ClusterRole", name: "view", namespace: nil))
    model.groupInput = "devs"
    model.addGroups()
    #expect(await model.save(context: context(transport)))
    let post = try #require(transport.writes.first)
    #expect(post.path.hasSuffix("/clusterrolebindings"))
    #expect(try JSONValue.parse(try #require(post.body))["subjects"] == [["name": "devs", "kind": "Group"]])
  }

  @Test func editsOnlyTheSubjectsOfABinding() async throws {
    let transport = echo()
    let binding = F.roleBinding()
    let model = BindingDialogModel<RoleBinding>(editing: binding)
    #expect(model.isEditing && model.name == "rb" && model.role?.name == "reader")
    #expect(model.users == ["ann"] && model.groups == ["devs"] && model.accounts.count == 1)
    model.removeUser("ann")
    model.toggle(AccountKey(name: "other", namespace: "ci"))
    #expect(await model.save(context: context(transport)))

    let patch = try #require(transport.writes.first)
    #expect(patch.method == "PATCH")
    let patchBody = try #require(patch.body)
    let subjects = try #require(try JSONValue.parse(patchBody)["subjects"]?.arrayValue)
    #expect(subjects.map { $0["name"]?.stringValue } == ["builder", "other", "devs"])
    #expect(subjects[0]["namespace"] == "ci")
  }

  @Test func needsASubjectBeforeItSaves() {
    let model = BindingDialogModel<ClusterRoleBinding>(editing: nil)
    model.choose(RoleChoice(kind: "ClusterRole", name: "view", namespace: nil))
    #expect(!model.canSave)
    model.userInput = "ann"
    model.addUsers()
    #expect(model.canSave)
  }

  @Test func showsTheErrorOfAFailedSave() async {
    let transport = ScriptedTransport { _ in (409, #"{"kind":"Status","code":409,"message":"already exists"}"#) }
    let context = context(transport)
    let model = BindingDialogModel<ClusterRoleBinding>(editing: nil)
    model.choose(RoleChoice(kind: "ClusterRole", name: "view", namespace: nil))
    model.userInput = "ann"
    model.addUsers()
    #expect(await model.save(context: context) == false)
  }

  @Test func offersTheRolesOfTheNamespaceAndTheClusterRoles() {
    let model = BindingDialogModel<RoleBinding>(editing: nil)
    #expect(model.roleOptions.isEmpty)
    #expect(model.accountOptions.isEmpty)
    model.accounts = [AccountKey(name: "gone", namespace: "x")]
    #expect(model.accountOptions == [AccountKey(name: "gone", namespace: "x")])
  }
}

@MainActor
@Suite struct BindingListTests {
  typealias F = AccessFixtures

  @Test func listsTheColumnsOfTheElectronTables() {
    let context = ResourceKitFixtures.context(session: ResourceKitFixtures.session())
    #expect(
      RoleBindingsResources.columns(context).map(\.id) == ["name", "namespace", "role", "types", "bindings", "age"])
    #expect(
      ClusterRoleBindingsResources.columns(context).map(\.id) == ["name", "cluster-role", "types", "bindings", "age"])
  }

  @Test func namesTheTablesAsElectronDoes() {
    #expect(RoleBindingsResources.list.tableId == "access_role_bindings")
    #expect(ClusterRoleBindingsResources.list.tableId == "access_cluster_role_bindings")
  }

  @Test func showsTheTypesAndNamesOfTheSubjects() {
    let binding = F.roleBinding()
    #expect(binding.subjectTypes == "Group, ServiceAccount, User")
    #expect(binding.subjectNames == "ann, devs, builder")
  }
}
