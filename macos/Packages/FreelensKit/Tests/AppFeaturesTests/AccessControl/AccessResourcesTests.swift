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

@Suite struct RoleRulesTests {
  @Test func showsTheFieldsOfARuleThatItHas() {
    let rule = AccessFixtures.decode(
      PolicyRule.self,
      #"{"apiGroups":["","apps"],"resources":["pods"],"verbs":["get","list"],"resourceNames":["web"]}"#)
    let rows = RoleRulesLogic.rows(rule)
    #expect(rows.map(\.name) == ["Resources", "Verbs", "Api Groups", "Resource Names"])
    #expect(rows.map(\.value) == ["pods", "get, list", "'', apps", "web"])
  }

  @Test func leavesOutTheFieldsAndShowsAnEmptyList() {
    let rule = AccessFixtures.decode(PolicyRule.self, #"{"verbs":["*"]}"#)
    #expect(RoleRulesLogic.rows(rule) == [RoleRulesLogic.Rule(name: "Verbs", value: "*")])
    #expect(RoleRulesLogic.rows(AccessFixtures.decode(PolicyRule.self, #"{"resources":[]}"#)).first?.value == "")
  }
}

@MainActor
@Suite struct AccessListTests {
  func context(_ transport: ScriptedTransport = ScriptedTransport()) -> ResourceContext {
    ResourceKitFixtures.context(session: ResourceKitFixtures.session(transport: transport), page: "/roles")
  }

  @Test func namesTheListsAsElectronDoes() {
    #expect(RolesResources.list.tableId == "access_roles")
    #expect(ClusterRolesResources.list.tableId == "access_cluster_roles")
    #expect(ServiceAccountsResources.list.tableId == "access_service_accounts")
    #expect(PodSecurityPoliciesResources.list.tableId == "access_pod_security_policies")
    #expect(RolesResources.list.title == "Roles")
    #expect(ClusterRolesResources.list.title == "Cluster Roles")
    #expect(ServiceAccountsResources.list.title == "Service Accounts")
  }

  @Test func listsTheColumns() {
    let context = context()
    #expect(RolesResources.columns(context).map(\.id) == ["name", "namespace", "age"])
    #expect(ClusterRolesResources.columns(context).map(\.id) == ["name", "age"])
    #expect(PodSecurityPoliciesResources.columns(context).map(\.id) == ["name", "privileged", "volumes", "age"])
  }

  @Test func createsARoleWithAnEmptyBodyInItsNamespace() async throws {
    let transport = ScriptedTransport { _ in (200, #"{"metadata":{"name":"r","namespace":"team"}}"#) }
    let model = AccessCreateModel()
    model.name = "r"
    model.namespace = "team"
    #expect(await model.create(Role.self, namespaced: true, fallback: "x", context: context(transport)))
    let post = try #require(transport.writes.first)
    #expect(post.method == "POST")
    #expect(post.path.hasSuffix("/namespaces/team/roles"))
    let body = try #require(post.body)
    #expect(try JSONValue.parse(body)["metadata"]?["name"] == "r")
  }

  @Test func createsAClusterRoleWithoutANamespace() async throws {
    let transport = ScriptedTransport { _ in (200, #"{"metadata":{"name":"r"}}"#) }
    let model = AccessCreateModel()
    model.name = "r"
    #expect(await model.create(ClusterRole.self, namespaced: false, fallback: "x", context: context(transport)))
    let post = try #require(transport.writes.first)
    #expect(post.path.hasSuffix("/clusterroles"))
  }

  @Test func keepsTheDialogOpenWhenTheCreateFails() async {
    let transport = ScriptedTransport { _ in (403, #"{"kind":"Status","code":403,"message":"forbidden"}"#) }
    let model = AccessCreateModel()
    model.name = "r"
    #expect(await model.create(ClusterRole.self, namespaced: false, fallback: "x", context: context(transport)) == false)
    #expect(!model.isCreating)
  }

  @Test func needsAName() {
    let model = AccessCreateModel()
    #expect(!model.hasName)
    model.name = "  "
    #expect(!model.hasName)
    model.name = "a"
    #expect(model.hasName)
  }
}

@MainActor
@Suite struct ServiceAccountTests {
  typealias F = AccessFixtures

  func context(_ transport: ScriptedTransport) -> ResourceContext {
    ResourceKitFixtures.context(session: ResourceKitFixtures.session(transport: transport), page: "/service-accounts")
  }

  @Test func findsTheTokensOfAnAccountInItsNamespace() {
    let secrets = [
      F.secret("t1", account: "builder"), F.secret("t2", account: "other"), F.secret("t3"),
      F.secret("t4", namespace: "elsewhere", account: "builder"),
    ]
    #expect(ServiceAccountSecrets.tokens(of: F.serviceAccount(), in: secrets).map(\.name) == ["t1"])
  }

  @Test func createsTheAccountThenReadsItAgainForItsSecrets() async throws {
    let transport = ScriptedTransport { request in
      if request.method == "GET" {
        return (200, #"{"metadata":{"name":"builder","namespace":"ci"},"secrets":[{"name":"builder-token"}]}"#)
      }
      return (201, #"{"metadata":{"name":"builder","namespace":"ci"}}"#)
    }
    let model = AccessCreateModel()
    model.name = "  Builder "
    model.namespace = "ci"
    #expect(await ServiceAccountsResources.create(model, context: context(transport)))
    #expect(model.name == "builder")
    let methods = transport.requests.filter { !$0.path.contains("watch=") }.map(\.method)
    #expect(methods.contains("POST") && methods.last == "GET")
    let post = try #require(transport.writes.first)
    #expect(post.path.hasSuffix("/namespaces/ci/serviceaccounts"))
  }

  @Test func offersTheKubeconfigOfAnAccount() throws {
    let context = context(ScriptedTransport())
    let items = ServiceAccountsResources.kind.menu(for: F.serviceAccount(), context: context)
    #expect(items.map(\.title) == ["Kubeconfig", "Delete"])
  }

  @Test func readsTheKubeconfigFromTheRouteOfMain() async throws {
    let transport = ScriptedTransport { _ in (200, "apiVersion: v1\nkind: Config\n") }
    let client = KubeClient(transport: transport)
    let text = try await ServiceAccountKubeconfig.load(F.serviceAccount("my sa", namespace: "ci"), client: client, clusterId: "c1")
    #expect(text == "apiVersion: v1\nkind: Config\n")
    let request = try #require(transport.requests.first)
    #expect(request.method == "GET")
    #expect(request.path == "/api/kubeconfig/service-account/ci/my%20sa")
  }
}

@Suite struct PodSecurityPolicyTests {
  func policy(_ spec: String) -> PodSecurityPolicy {
    AccessFixtures.decode(
      PodSecurityPolicy.self,
      #"{"apiVersion":"policy/v1beta1","kind":"PodSecurityPolicy","metadata":{"name":"restricted","uid":"u"},"spec":\#(spec)}"#
    )
  }

  @Test func readsTheDriversAndHostPathsOfAPolicy() {
    let spec = policy(
      #"{"allowedCSIDrivers":[{"name":"a"},{"name":"b"}],"allowedFlexVolumes":[{"driver":"f"}],"allowedHostPaths":[{"pathPrefix":"/data","readOnly":true},{"pathPrefix":"/tmp"}]}"#
    ).spec!
    #expect(PodSecurityPolicyLogic.csiDrivers(spec) == "a, b")
    #expect(PodSecurityPolicyLogic.flexVolumes(spec) == "f")
    let paths = PodSecurityPolicyLogic.hostPaths(spec)
    #expect(paths?.map(\.prefix) == ["/data", "/tmp"])
    #expect(paths?.map(\.readOnly) == [true, false])
  }

  @Test func leavesOutWhatThePolicyDoesNotSet() {
    let spec = policy("{}").spec!
    #expect(PodSecurityPolicyLogic.csiDrivers(spec) == nil)
    #expect(PodSecurityPolicyLogic.hostPaths(spec) == nil)
    #expect(PodSecurityPolicyLogic.yesNo(nil) == "No")
    #expect(PodSecurityPolicyLogic.yesNo(true) == "Yes")
  }

  @Test func showsTheNamesOfARuntimeClass() {
    let spec = policy(#"{"runtimeClass":{"allowedRuntimeClassNames":["gvisor","kata"]}}"#).spec!
    #expect(PodSecurityPolicyLogic.names(spec.runtimeClass?["allowedRuntimeClassNames"]) == "gvisor, kata")
  }

  @Test func showsThePrivilegeAndTheVolumes() {
    let value = policy(#"{"privileged":true,"volumes":["secret","configMap"]}"#)
    #expect(value.isPrivileged)
    #expect(value.volumes == ["secret", "configMap"])
    #expect(!policy("{}").isPrivileged)
  }
}
