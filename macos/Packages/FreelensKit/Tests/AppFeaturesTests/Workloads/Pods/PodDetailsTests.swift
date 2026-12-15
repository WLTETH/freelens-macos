/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import DesignSystem
import Foundation
import KubeKit
import SidecarClient
import SwiftUI
import Testing

@testable import AppFeatures

@MainActor
@Suite struct PodDetailsTests {
  @Test func theKindShowsTheDetailsOfAPod() {
    let context = ResourceKitFixtures.context(
      session: ResourceKitFixtures.session(), page: "/pods", registrations: PodsResources.registrations)
    #expect(PodsResources.kind.details != nil)
    #expect(PodsResources.kind.showsEvents)
    _ = PodsResources.kind.details?(PodFixtures.running(), context)
  }

  @Test func sortsConditionsByTimeThenPriority() {
    let conditions = [
      KubeCondition(type: "Ready", status: "True", lastTransitionTime: "2026-01-01T10:00:05Z"),
      KubeCondition(type: "PodScheduled", status: "True", lastTransitionTime: "2026-01-01T10:00:00Z"),
      KubeCondition(type: "Initialized", status: "True", lastTransitionTime: "2026-01-01T10:00:00Z"),
      KubeCondition(type: "ContainersReady", status: "True", lastTransitionTime: "2026-01-01T10:00:05Z"),
    ]
    #expect(
      PodDetailsContent.sorted(conditions).map(\.type) == ["Ready", "ContainersReady", "Initialized", "PodScheduled"])
  }

  @Test func showsFalseAndUnknownConditionsAsErrors() {
    #expect(PodDetailsContent.tone(KubeCondition(type: "Ready", status: "False")) == .error)
    #expect(PodDetailsContent.tone(KubeCondition(type: "Ready", status: "Unknown")) == .error)
    #expect(PodDetailsContent.tone(KubeCondition(type: "Ready", status: "True")) == nil)
  }

  @Test func listsEachFieldOfAConditionInItsTooltip() {
    let text = PodDetailsContent.tooltip(KubeCondition(type: "Ready", status: "False", reason: "NotReady", message: "m"))
    #expect(text == "Message: m\nReason: NotReady\nStatus: False\nType: Ready")
  }

  @Test func formatsTheTerminationGracePeriodWithADefaultOfThirtySeconds() {
    #expect(PodDetailsContent.terminationGracePeriod(PodFixtures.pod("p")) == "30s")
    #expect(
      PodDetailsContent.terminationGracePeriod(PodFixtures.pod("p", spec: ["terminationGracePeriodSeconds": 90]))
        == "90s")
  }

  @Test func usesTheListOfIPsBeforeTheSingleIP() {
    #expect(PodDetailsContent.addresses(["10.0.0.1", "fd00::1"], "10.0.0.1") == ["10.0.0.1", "fd00::1"])
    #expect(PodDetailsContent.addresses([], "10.0.0.2") == ["10.0.0.2"])
    #expect(PodDetailsContent.addresses([], nil).isEmpty)
    #expect(PodDetailsContent.addresses([], "").isEmpty)
  }

  @Test func listsRequestsAndLimitsAsKeyEqualsValue() {
    #expect(PodDetailsContent.resourceStrings(["memory": "64Mi", "cpu": "100m"]) == ["cpu=100m", "memory=64Mi"])
    #expect(PodDetailsContent.resourceStrings(nil).isEmpty)
  }

  @Test func formatsAPortAsTheElectronRowDoes() {
    func port(_ json: JSONValue) -> ContainerPort { ClusterFixtures.decode(ContainerPort.self, json) }
    #expect(PodContainerPortRow.text(port(["containerPort": 80])) == "80/TCP")
    #expect(
      PodContainerPortRow.text(port(["containerPort": 80, "name": "http", "hostPort": 8080, "protocol": "UDP"]))
        == "http: 0.0.0.0:8080 → 80/UDP")
    #expect(
      PodContainerPortRow.text(port(["containerPort": 80, "hostPort": 8080, "hostIP": "127.0.0.1"]))
        == "127.0.0.1:8080 → 80/TCP")
  }

  @Test func readsTheResizePolicyOfAContainer() {
    let container = ClusterFixtures.decode(
      Container.self,
      ["name": "a", "resizePolicy": [["resourceName": "cpu", "restartPolicy": "NotRequired"]]])
    #expect(PodContainerDetails.resizePolicies(container) == ["cpu=NotRequired"])
  }
}

@MainActor
@Suite struct PodVolumeRowsTests {
  private func rows(_ json: JSONValue, pod: Pod = PodFixtures.pod("web")) -> [PodVolumeRow] {
    PodVolumes.rows(ClusterFixtures.decode(PodVolume.self, json), pod: pod)
  }

  @Test func showsASecretVolume() {
    let rows = rows(["name": "creds", "secret": ["secretName": "db", "items": [["key": "user"], ["key": "pass"]]]])
    #expect(
      rows == [
        .value(name: "Kind", text: "secret"), .link(name: "Name", kind: "Secret", apiVersion: "v1", target: "db"),
        .list(name: "Items", items: ["user", "pass"]), .value(name: "Default File Mode", text: "0o644"),
        .value(name: "Optional", text: "false"),
      ])
  }

  @Test func showsAConfigMapAndAClaim() {
    #expect(
      rows(["name": "c", "configMap": ["name": "settings"]])
        == [
          .value(name: "Kind", text: "configMap"),
          .link(name: "Name", kind: "ConfigMap", apiVersion: "v1", target: "settings"),
        ])
    #expect(
      rows(["name": "d", "persistentVolumeClaim": ["claimName": "data"]]).last
        == .link(name: "Name", kind: "PersistentVolumeClaim", apiVersion: "v1", target: "data"))
  }

  @Test func showsEmptyDirAndHostPathWithTheirDefaults() {
    #expect(
      rows(["name": "e", "emptyDir": [:]])
        == [.value(name: "Kind", text: "emptyDir"), .value(name: "Medium", text: "<node's default medium>")])
    #expect(
      rows(["name": "e", "emptyDir": ["medium": "Memory", "sizeLimit": "1Gi"]]).suffix(2)
        == [.value(name: "Medium", text: "Memory"), .value(name: "Size Limit", text: "1Gi")])
    #expect(
      rows(["name": "h", "hostPath": ["path": "/var/log"]]).suffix(2)
        == [
          .value(name: "Node's Host Filesystem Path", text: "/var/log"),
          .value(name: "Check Behaviour", text: "-- none --"),
        ])
  }

  @Test func showsTheSourcesOfAProjectedVolume() {
    let rows = rows([
      "name": "p",
      "projected": [
        "defaultMode": 420,
        "sources": [
          ["secret": ["name": "s", "items": [["key": "k", "path": "p", "mode": 256]]]],
          ["serviceAccountToken": ["path": "token", "audience": "api"]],
        ],
      ],
    ])
    #expect(rows.contains(.value(name: "Default Mount Mode", text: "0o644")))
    #expect(rows.contains(.list(name: "Items", items: ["k⇢p (0o400)"])))
    #expect(rows.contains(.title("Service Account Token")))
    #expect(rows.contains(.value(name: "Expiration", text: "3600s")))
    #expect(rows.contains(.value(name: "Audience", text: "api")))
  }

  @Test func showsTheFieldsOfAKindWithoutRowsOfItsOwn() {
    let rows = rows(["name": "n", "nfs": ["server": "10.0.0.9", "path": "/export", "readOnly": true]])
    #expect(
      rows == [
        .value(name: "Kind", text: "nfs"), .value(name: "Path", text: "/export"),
        .value(name: "Read Only", text: "true"), .value(name: "Server", text: "10.0.0.9"),
      ])
  }

  @Test func marksADeprecatedKind() {
    #expect(PodVolumes.deprecated.contains("gitRepo"))
    #expect(!PodVolumes.deprecated.contains("secret"))
  }

  @Test func namesTheTemplateOfAnEphemeralVolume() {
    let rows = rows(
      ["name": "scratch", "ephemeral": ["volumeClaimTemplate": ["metadata": ["labels": ["a": "b"]], "spec": ["accessModes": ["ReadWriteOnce"]]]]]
    )
    #expect(rows.contains(.value(name: "PVC Template Name", text: "web-scratch")))
    #expect(rows.contains(.labels(name: "Template Labels", labels: ["a=b"])))
  }

  @Test func turnsAKeyIntoWords() {
    #expect(PodVolumes.startCase("volumeID") == "Volume ID")
    #expect(PodVolumes.startCase("readOnly") == "Read Only")
    #expect(PodVolumes.startCase("fsType") == "Fs Type")
    #expect(PodVolumes.startCase("path") == "Path")
  }
}

@MainActor
@Suite struct PodEnvironmentTests {
  private func container(_ env: [JSONValue], envFrom: [JSONValue] = []) -> Container {
    ClusterFixtures.decode(
      Container.self,
      [
        "name": "app", "env": .array(env), "envFrom": .array(envFrom),
        "resources": ["limits": ["cpu": "2", "memory": "256Mi"], "requests": ["cpu": "500m"]],
      ])
  }

  private func map(_ name: String, _ data: [String: String]) -> ConfigMap {
    ClusterFixtures.decode(
      ConfigMap.self,
      [
        "apiVersion": "v1", "kind": "ConfigMap", "metadata": ["name": .string(name)],
        "data": .object(data.mapValues { .string($0) }),
      ])
  }

  @Test func ordersVariablesByName() {
    let pod = PodFixtures.pod("web", spec: ["containers": [PodFixtures.container("app")]])
    let app = container([["name": "B", "value": "2"], ["name": "A", "value": "1"]])
    let variables = PodEnvironment.variables(pod: pod, container: app, configMaps: [:])
    #expect(variables == [.init(name: "A", value: .text("1")), .init(name: "B", value: .text("2"))])
  }

  @Test func resolvesFieldReferencesFromThePod() {
    let pod = PodFixtures.pod(
      "web", annotations: ["team": "x"], spec: ["nodeName": "n1"],
      status: ["podIP": "10.0.0.5", "podIPs": [["ip": "10.0.0.5"], ["ip": "fd00::5"]]])
    func field(_ path: String) -> String? { PodEnvironment.resolvePodField(pod, path) }
    #expect(field("metadata.name") == "web")
    #expect(field("metadata.namespace") == "default")
    #expect(field("spec.nodeName") == "n1")
    #expect(field("status.podIP") == "10.0.0.5")
    #expect(field("status.podIPs") == "10.0.0.5,fd00::5")
    #expect(field("metadata.annotations['team']") == "x")
    #expect(field("metadata.nothing") == nil)
  }

  @Test func showsTheNameOfAReferenceItCannotResolve() {
    let pod = PodFixtures.pod("web")
    let app = container([
      ["name": "F", "valueFrom": ["fieldRef": ["fieldPath": "spec.nothing"]]],
      ["name": "C", "valueFrom": ["configMapKeyRef": ["name": "cm", "key": "k"]]],
      ["name": "S", "valueFrom": ["secretKeyRef": ["name": "sec", "key": "pw"]]],
    ])
    let variables = PodEnvironment.variables(pod: pod, container: app, configMaps: [:])
    #expect(variables.map(\.value) == [
      .text("configMapKeyRef(cm)[k])"), .text("fieldRef(spec.nothing)"), .secret(name: "sec", key: "pw"),
    ])
  }

  @Test func readsAConfigMapKeyOnceTheMapLoads() {
    let pod = PodFixtures.pod("web")
    let app = container([["name": "C", "valueFrom": ["configMapKeyRef": ["name": "cm", "key": "k"]]]])
    let variables = PodEnvironment.variables(pod: pod, container: app, configMaps: ["cm": map("cm", ["k": "v"])])
    #expect(variables.first?.value == .text("v"))
  }

  @Test func resolvesResourceFieldReferences() {
    let pod = PodFixtures.pod("web")
    let app = container([
      ["name": "CPU", "valueFrom": ["resourceFieldRef": ["resource": "limits.cpu"]]],
      ["name": "MEM", "valueFrom": ["resourceFieldRef": ["resource": "limits.memory", "divisor": "1048576"]]],
      ["name": "REQ", "valueFrom": ["resourceFieldRef": ["resource": "requests.memory", "divisor": "1Mi"]]],
    ])
    let values = PodEnvironment.variables(pod: pod, container: app, configMaps: [:]).map(\.value)
    // Sorted by name: CPU, MEM, REQ.
    #expect(values[0] == .text("2"))
    #expect(values[1] == .text("256"))
    #expect(values[2] == .text("resourceFieldRef(requests.memory))"))
  }

  @Test func listsTheVariablesOfEnvFromWithTheirPrefix() {
    let app = container([], envFrom: [["prefix": "APP_", "configMapRef": ["name": "cm"]], ["secretRef": ["name": "missing"]]])
    let secret = ClusterFixtures.decode(
      Secret.self, ["apiVersion": "v1", "kind": "Secret", "metadata": ["name": "sec"], "data": ["pw": "c2VjcmV0"]])
    let variables = PodEnvironment.fromVariables(
      container: app, configMaps: ["cm": map("cm", ["a": "1", "b": "2"])], secrets: ["sec": secret])
    #expect(variables.map(\.name) == ["APP_a", "APP_b"])
    #expect(PodEnvironment.references(of: app) == [.init(kind: "ConfigMap", name: "cm"), .init(kind: "Secret", name: "missing")])
    let withSecret = container([], envFrom: [["secretRef": ["name": "sec"]]])
    #expect(
      PodEnvironment.fromVariables(container: withSecret, configMaps: [:], secrets: ["sec": secret]).map(\.value)
        == [.secret(name: "sec", key: "pw")])
  }

  @Test func decodesASecretValueOrKeepsItAsItIs() {
    #expect(PodEnvironment.decodeSecret("c2VjcmV0") == "secret")
    #expect(PodEnvironment.decodeSecret("not base64!") == "not base64!")
    #expect(PodEnvironment.decodeSecret(nil) == "")
  }

  @Test func readsLodashPaths() {
    #expect(PodEnvironment.pathTokens("a.b[0]['c.d']") == [.key("a"), .key("b"), .index(0), .key("c.d")])
  }
}

@Suite struct PodTolerationsTableTests {
  private let tolerations = [
    ClusterFixtures.decode(Toleration.self, ["key": "b", "operator": "Exists", "effect": "NoSchedule", "tolerationSeconds": 30]),
    ClusterFixtures.decode(Toleration.self, ["key": "a", "operator": "Equal", "value": "x", "effect": "NoExecute"]),
    ClusterFixtures.decode(Toleration.self, ["key": "c", "operator": "Exists", "tolerationSeconds": 5]),
  ]

  private func keys(_ sort: ListSortParams) -> [String] {
    PodTolerationsTable.sorted(tolerations, by: sort).map { $0.key ?? "" }
  }

  @Test func keepsTheOrderWithoutASort() {
    #expect(keys(ListSortParams()) == ["b", "a", "c"])
  }

  @Test func sortsByKeyAndSeconds() {
    #expect(keys(ListSortParams(sortBy: "key", orderBy: .asc)) == ["a", "b", "c"])
    #expect(keys(ListSortParams(sortBy: "key", orderBy: .desc)) == ["c", "b", "a"])
    #expect(keys(ListSortParams(sortBy: "seconds", orderBy: .asc)) == ["a", "c", "b"])
    #expect(keys(ListSortParams(sortBy: "seconds", orderBy: .desc)) == ["b", "c", "a"])
  }

  @Test func doesNotSortByValueAsElectronDoesNot() {
    #expect(keys(ListSortParams(sortBy: "value", orderBy: .asc)) == ["b", "a", "c"])
    #expect(PodTolerationsTable.toggled(ListSortParams(), column: .value) == ListSortParams())
    #expect(
      PodTolerationsTable.toggled(ListSortParams(), column: .key) == ListSortParams(sortBy: "key", orderBy: .asc))
  }
}
