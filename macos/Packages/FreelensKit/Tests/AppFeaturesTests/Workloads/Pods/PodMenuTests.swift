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
@Suite struct PodMenuTests {
  private func context() -> ResourceContext {
    ResourceKitFixtures.context(
      session: ResourceKitFixtures.session(), page: "/pods", registrations: PodsResources.registrations)
  }

  private func twoContainerPod() -> Pod {
    PodFixtures.pod(
      "web", annotations: ["kubectl.kubernetes.io/default-container": "side"],
      spec: ["containers": [PodFixtures.container("app"), PodFixtures.container("side"), PodFixtures.container("stopped")]],
      status: [
        "phase": "Running",
        "containerStatuses": [
          PodFixtures.status("app", running: true, ready: true), PodFixtures.status("side", running: true, ready: true),
          PodFixtures.status("stopped", terminated: ("Completed", 0)),
        ],
      ])
  }

  @Test func offersOnlyTheDeleteModesBeforeTheDockSetsItsActions() {
    let context = context()
    let items = PodsResources.kind.menu(for: PodFixtures.running(), context: context)
    #expect(items.map(\.title) == ["Delete", "Force Delete"])
    #expect(PodsResources.menuItems(PodFixtures.running(), context: context).isEmpty)
  }

  @Test func offersOneItemPerActionForAPodWithOneContainer() {
    let context = context()
    context.actions.logs = { _, _ in }
    context.actions.shell = { _, _ in }
    context.actions.attach = { _, _ in }
    let titles = PodsResources.kind.menu(for: PodFixtures.running(), context: context).map(\.title)
    #expect(titles == ["Attach to Pod", "Shell", "Logs", "Delete", "Force Delete"])
  }

  @Test func offersASubmenuOfContainersAndMarksTheDefault() {
    let context = context()
    context.actions.logs = { _, _ in }
    context.actions.shell = { _, _ in }
    context.actions.attach = { _, _ in }
    let items = PodsResources.menuItems(twoContainerPod(), context: context)
    #expect(items.map(\.title) == ["Attach to Pod", "Shell", "Logs"])
    // Shell and attach take running containers; logs takes all of them.
    #expect(items[0].children.map(\.title) == ["app", "side (default)"])
    #expect(items[1].children.map(\.title) == ["app", "side (default)"])
    #expect(items[2].children.map(\.title) == ["app", "side (default)", "stopped"])
    let ids = items.flatMap(\.children).map(\.id)
    #expect(Set(ids).count == ids.count)
  }

  @Test func leavesOutShellAndAttachForAPodWithNoRunningContainer() {
    let context = context()
    context.actions.shell = { _, _ in }
    context.actions.attach = { _, _ in }
    let pod = PodFixtures.pod(
      "done", spec: ["containers": [PodFixtures.container("a")]],
      status: ["phase": "Succeeded", "containerStatuses": [PodFixtures.status("a", terminated: ("Completed", 0))]])
    #expect(PodsResources.menuItems(pod, context: context).isEmpty)
  }

  @Test func runsTheActionOnTheContainerAndClosesTheDetails() {
    let context = context()
    var called: [(String, String?)] = []
    context.actions.logs = { reference, container in called.append((reference.name, container)) }
    context.session.detailsLink = "/api/v1/namespaces/default/pods/web"
    let item = PodsResources.menuItems(twoContainerPod(), context: context).first?.children.first { $0.id == "pod-logs-menu:stopped" }
    item?.action()
    #expect(called.count == 1)
    #expect(called.first?.0 == "web")
    #expect(called.first?.1 == "stopped")
    #expect(context.session.detailsLink == nil)
  }

  @Test func offersDebugOnceTheDockSetsItAndGreysItOutWithTheReason() {
    let context = context()
    context.actions.debug = { _, _ in }
    let scheduled = PodFixtures.pod(
      "web", spec: ["nodeName": "n1", "containers": [PodFixtures.container("a")]], status: ["phase": "Running"])
    let item = PodsResources.menuItems(scheduled, context: context).first
    #expect(item?.title == "Debug..." && item?.isDisabled == false && item?.help == "Debug pod")
    let done = PodFixtures.pod("done", spec: ["containers": [PodFixtures.container("a")]], status: ["phase": "Failed"])
    let greyed = PodsResources.menuItems(done, context: context).first
    #expect(greyed?.isDisabled == true && greyed?.help == "This pod is terminating or has finished.")
  }

  @Test func addsEditOnceTheDockSetsIt() {
    let context = context()
    context.actions.edit = { _ in }
    let titles = PodsResources.kind.menu(for: PodFixtures.running(), context: context).map(\.title)
    #expect(titles == ["Edit", "Delete", "Force Delete"])
  }
}
