/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Testing

@testable import DesignSystem

@Suite struct DeleteModeTests {
  @Test func offersForceDeleteForARunningPod() {
    let pod = DeletableObject(kind: "Pod", name: "a", podPhase: "Running")
    #expect(pod.deleteModes == [.forceDelete, .delete])
  }

  @Test func offersOnlyDeleteForAPodWithoutGracePeriod() {
    let pod = DeletableObject(kind: "Pod", name: "a", podPhase: "Running", terminationGracePeriodSeconds: 0)
    #expect(pod.deleteModes == [.delete])
  }

  @Test(arguments: ["Succeeded", "Failed", "Unknown"])
  func offersOnlyDeleteForAPodInATerminalPhase(phase: String) {
    #expect(DeletableObject(kind: "Pod", name: "a", podPhase: phase).deleteModes == [.delete])
    #expect(DeletableObject(kind: "Pod", name: "a", isTerminating: true, podPhase: phase).deleteModes == [.delete])
  }

  @Test func offersForceFinalizeForATerminatingPodWithFinalizers() {
    let pod = DeletableObject(kind: "Pod", name: "a", isTerminating: true, hasFinalizers: true, podPhase: "Running")
    #expect(pod.deleteModes == [.forceFinalize])
  }

  @Test func offersForceDeleteForATerminatingPodWithActiveContainers() {
    let pod = DeletableObject(kind: "Pod", name: "a", isTerminating: true, podPhase: "Pending", hasActiveContainers: true)
    #expect(pod.deleteModes == [.forceDelete])
  }

  @Test func offersDeleteForATerminatingPodWhoseContainersStopped() {
    let pod = DeletableObject(kind: "Pod", name: "a", isTerminating: true, podPhase: "Pending")
    #expect(pod.deleteModes == [.delete])
  }

  @Test func offersDeleteOrForceFinalizeForOtherKinds() {
    #expect(DeletableObject(kind: "Deployment", name: "a").deleteModes == [.delete])
    #expect(DeletableObject(kind: "Deployment", name: "a", isTerminating: true).deleteModes == [.delete])
    #expect(
      DeletableObject(kind: "Deployment", name: "a", isTerminating: true, hasFinalizers: true).deleteModes
        == [.forceFinalize])
  }

  @Test func namesObjectAndClusterInTheQuestion() {
    let pod = DeletableObject(kind: "Pod", namespace: "default", name: "nginx")
    let message = pod.deleteMessage(mode: .forceDelete, clusterName: "kind-dev")
    #expect(String(message.characters) == "Force Delete Pod default/nginx from kind-dev?")
    let node = DeletableObject(kind: "Node", name: "worker")
    #expect(String(node.deleteMessage(mode: .delete, clusterName: "kind-dev").characters) == "Delete Node worker from kind-dev?")
  }

  @MainActor @Test func listsExtraItemsThenEditThenDeleteModes() {
    let pod = DeletableObject(kind: "Pod", name: "a", podPhase: "Running")
    let items = ObjectMenuItems.standard(
      for: pod, clusterName: "c", isEditable: true, isRemovable: true, confirm: ConfirmPresenter(),
      extraItems: [ObjectMenuItem(id: "logs", title: "Logs", systemImage: "text.alignleft", action: {})],
      onEdit: {}, onDelete: { _ in })
    #expect(items.map(\.title) == ["Logs", "Edit", "Delete", "Force Delete"])
  }

  @MainActor @Test func leavesOutEditAndDeleteWhenNotAllowed() {
    let items = ObjectMenuItems.standard(
      for: DeletableObject(kind: "Node", name: "a"), clusterName: "c", isEditable: false, isRemovable: false,
      confirm: ConfirmPresenter(), onEdit: {}, onDelete: { _ in })
    #expect(items.isEmpty)
  }

  @MainActor @Test func deleteAsksFirstAndDeletesOnConfirm() async {
    let confirm = ConfirmPresenter()
    var deleted: [DeleteMode] = []
    let items = ObjectMenuItems.standard(
      for: DeletableObject(kind: "Node", name: "a"), clusterName: "c", isEditable: false, isRemovable: true,
      confirm: confirm, onEdit: {}, onDelete: { deleted.append($0) })
    items[0].action()
    #expect(deleted.isEmpty)
    #expect(confirm.request?.labelOk == "Delete")
    await confirm.confirmRequest()
    #expect(deleted == [.delete])
    #expect(confirm.request == nil)
  }

  @MainActor @Test func editAndConfirmedDeleteCloseTheDetailsFirst() async {
    let confirm = ConfirmPresenter()
    var events: [String] = []
    let items = ObjectMenuItems.standard(
      for: DeletableObject(kind: "Node", name: "a"), clusterName: "c", isEditable: true, isRemovable: true,
      confirm: confirm, hideDetails: { events.append("hide") }, onEdit: { events.append("edit") },
      onDelete: { _ in events.append("delete") })
    let edit = items.first { $0.title == "Edit" }
    let delete = items.first { $0.title == "Delete" }
    edit?.action()
    #expect(events == ["hide", "edit"])
    delete?.action()
    #expect(events == ["hide", "edit"])
    await confirm.confirmRequest()
    #expect(events == ["hide", "edit", "hide", "delete"])
  }
}
