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

@Suite struct PodDisplayTests {
  private func typed(_ pod: Pod, _ name: String) -> ContainerWithType {
    pod.allContainersWithType.first { $0.name == name }!
  }

  private func twoContainers(status: [JSONValue]) -> Pod {
    PodFixtures.pod(
      "p", annotations: ["kubectl.kubernetes.io/default-container": "side"],
      spec: [
        "containers": [PodFixtures.container("app"), PodFixtures.container("side")],
        "initContainers": [PodFixtures.container("init")],
        "ephemeralContainers": [PodFixtures.container("debug")],
      ],
      status: ["phase": "Running", "containerStatuses": .array(status)])
  }

  @Test func namesTheClassOfAContainerAsTheElectronListDoes() {
    let pod = twoContainers(status: [])
    func name(_ container: String, _ status: JSONValue?) -> String {
      let decoded = status.map { ClusterFixtures.decode(PodContainerStatus.self, $0) }
      return PodDisplay.containerClass(typed(pod, container), decoded)
    }
    #expect(name("app", nil) == "")
    #expect(name("app", PodFixtures.status("app", running: true, ready: true)) == "running")
    #expect(name("app", PodFixtures.status("app", running: true, ready: true, restarts: 1)) == "restarted")
    #expect(name("app", PodFixtures.status("app", running: true)) == "waiting")
    #expect(name("app", PodFixtures.status("app", waiting: "CrashLoopBackOff")) == "waiting")
    #expect(name("app", PodFixtures.status("app", terminated: ("Error", 1))) == "terminated")
    #expect(name("debug", PodFixtures.status("debug", running: true)) == "container-ephemeral")
    #expect(name("debug", PodFixtures.status("debug", running: true, lastTerminated: true)) == "terminated")
  }

  @Test func mapsContainerClassesToBrickStates() {
    let pod = twoContainers(status: [])
    func brick(_ status: JSONValue) -> BrickState {
      PodDisplay.brick(typed(pod, "app"), ClusterFixtures.decode(PodContainerStatus.self, status))
    }
    #expect(brick(PodFixtures.status("app", running: true, ready: true)) == .running)
    #expect(brick(PodFixtures.status("app", running: true, ready: true, restarts: 3)) == .restarted)
    #expect(brick(PodFixtures.status("app", terminated: ("Completed", 0))) == .terminated)
    #expect(brick(PodFixtures.status("app", running: true)) == .waiting)
  }

  @Test func summarizesTheStateOfAContainerForItsTooltip() {
    let pod = twoContainers(status: [
      PodFixtures.status("app", terminated: ("Error", 137), ready: false, restarts: 2),
      PodFixtures.status("side", running: true, ready: true),
      PodFixtures.status("init", terminated: ("Completed", 0)),
    ])
    let statuses = pod.containerStatuses()
    func status(_ name: String) -> PodContainerStatus? { statuses.first { $0.name == name } }
    #expect(
      PodDisplay.brickTooltip(typed(pod, "app"), status("app"), isDefault: false).hasPrefix(
        "app terminated, restarted - Error (exit code: 137)\n"))
    #expect(
      PodDisplay.brickTooltip(typed(pod, "side"), status("side"), isDefault: true)
        == "side running, ready, default\nStarted At: 2026-01-01T10:00:00Z")
    #expect(
      PodDisplay.stateSummary(typed(pod, "init"), status("init"), state: "terminated")
        == "terminated, init - Completed (exit code: 0)")
    #expect(PodDisplay.brickTooltip(typed(pod, "debug"), nil, isDefault: false) == "debug")
  }

  @Test func listsTheFieldsOfAWaitingState() {
    let state = ClusterFixtures.decode(
      ContainerState.self, ["waiting": ["reason": "ImagePullBackOff", "message": "back-off pulling"]])
    let fields = PodDisplay.stateFields(state)
    #expect(fields.map(\.0) == ["Reason", "Message"])
    #expect(fields.map(\.1) == ["ImagePullBackOff", "back-off pulling"])
  }

  @Test func picksTheDefaultContainerLikeKubectl() {
    #expect(PodDisplay.defaultContainerName(of: twoContainers(status: [])) == "side")
    let plain = PodFixtures.pod("p", spec: ["containers": [PodFixtures.container("a"), PodFixtures.container("b")]])
    #expect(PodDisplay.defaultContainerName(of: plain) == "a")
    let unknown = PodFixtures.pod(
      "p", annotations: ["kubectl.kubernetes.io/default-container": "zzz"],
      spec: ["containers": [PodFixtures.container("a")]])
    #expect(PodDisplay.defaultContainerName(of: unknown) == "a")
    #expect(PodDisplay.defaultContainerName(of: PodFixtures.pod("empty")) == nil)
  }

  @Test func coloursTheStatusAsThePodStylesheetDoes() {
    #expect(PodDisplay.tone(forStatus: "Running") == .ok)
    #expect(PodDisplay.tone(forStatus: "Pending") == .warning)
    #expect(PodDisplay.tone(forStatus: "Failed") == .error)
    #expect(PodDisplay.tone(forStatus: "Evicted") == .error)
    #expect(PodDisplay.tone(forStatus: "Succeeded") == .success)
    #expect(PodDisplay.tone(forStatus: "Terminating") == .terminated)
    #expect(PodDisplay.tone(forStatus: "Finalizing") == .terminated)
    #expect(PodDisplay.tone(forStatus: "Unknown") == nil)
    #expect(PodDisplay.tone(forStatus: "Waiting") == .warning)
  }

  @Test func formatsThePortsColumn() {
    let pod = PodFixtures.pod(
      "p",
      spec: [
        "containers": [
          PodFixtures.container("a", ports: [["containerPort": 80], ["containerPort": 8080, "name": "http", "protocol": "UDP"]]),
          PodFixtures.container("b", ports: [["containerPort": 9090]]),
        ],
        "initContainers": [PodFixtures.container("i", ports: [["containerPort": 1]])],
      ])
    #expect(PodDisplay.portsLabel(pod) == "80, 8080, 9090")
    #expect(PodDisplay.portsTooltip(pod) == "80/TCP, http:8080/UDP, 9090/TCP")
    #expect(PodDisplay.portsLabel(PodFixtures.pod("none")) == "-")
  }

  @Test func formatsCPUAndMemoryAsTheElectronColumnsDo() {
    #expect(PodDisplay.cpuText(0.25) == "0.250")
    #expect(PodDisplay.cpuText(.nan) == "N/A")
    #expect(PodDisplay.memoryText(.nan) == "N/A")
    #expect(PodDisplay.memoryText(0) == "0.0Ki")
    #expect(PodDisplay.memoryText(512) == "0.5Ki")
    #expect(PodDisplay.memoryText(1536) == "1.5Ki")
    #expect(PodDisplay.memoryText(128 * 1024 * 1024) == "128.0Mi")
    #expect(PodDisplay.memoryText(3 * 1024 * 1024 * 1024) == "3.0Gi")
  }

  @Test func offersTheDeleteModesOfThePodMenu() {
    func modes(_ pod: Pod) -> [DeleteMode] { PodDisplay.deletable(pod).deleteModes }
    #expect(modes(PodFixtures.running()) == [.forceDelete, .delete])
    #expect(modes(PodFixtures.pod("p", status: ["phase": "Succeeded"])) == [.delete])
    #expect(modes(PodFixtures.pod("p", status: ["phase": "Failed"])) == [.delete])
    #expect(modes(PodFixtures.pod("p", spec: ["terminationGracePeriodSeconds": 0], status: ["phase": "Running"])) == [.delete])
    #expect(
      modes(PodFixtures.pod("p", deletionTimestamp: "2026-01-01T10:00:00Z", finalizers: ["f"], status: ["phase": "Running"]))
        == [.forceFinalize])
    #expect(
      modes(
        PodFixtures.pod(
          "p", deletionTimestamp: "2026-01-01T10:00:00Z",
          status: ["phase": "Running", "containerStatuses": [PodFixtures.status("a", running: true)]])) == [.forceDelete])
    #expect(
      modes(
        PodFixtures.pod(
          "p", deletionTimestamp: "2026-01-01T10:00:00Z",
          status: ["phase": "Pending", "containerStatuses": [PodFixtures.status("a", terminated: ("Error", 1))]]))
        == [.delete])
  }
}
