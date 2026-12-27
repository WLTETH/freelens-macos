/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import DesignSystem
import Foundation
import KubeKit
import Testing

@testable import AppFeatures

@MainActor
@Suite struct PortForwardPageTests {
  typealias ServiceRig = PortForwardFixtures.ServiceRig

  @Test func theClusterRegistersThePageOfThePortForwardsOnTheSidebarPath() {
    let resources = ClusterResources(
      registrations: ClusterResourcePages.all.flatMap { $0 }, notifications: nil, defaults: ResourceKitFixtures.defaults())
    #expect(resources.page(for: "/port-forwards") != nil)
    let sidebar = ClusterSidebarMenu.entries.filter { $0.parentId == ClusterSidebarMenu.ID.network }.compactMap(\.path)
    #expect(sidebar.contains("/port-forwards"))
  }

  @Test func hasTheColumnsOfTheElectronList() {
    let rig = ServiceRig()
    let columns = PortForwardsPage.columns(context: rig.context)
    #expect(
      columns.map(\.title) == ["Name", "Namespace", "Kind", "Pod Port", "Local Port", "Protocol", "Address", "Status"])
    #expect(columns.map(\.id) == ["name", "namespace", "kind", "port", "forwardPort", "protocol", "address", "status"])
  }

  @Test func sortsEveryColumnButAddress() {
    let rig = ServiceRig()
    let columns = PortForwardsPage.columns(context: rig.context)
    let forward = PortForwardFixtures.forward("web", namespace: "shop", port: 80, forwardPort: 8080)
    func key(_ id: String) -> SortKey? { columns.first { $0.id == id }?.sortKey?(forward) }
    #expect(key("name") == .text("web"))
    #expect(key("namespace") == .text("shop"))
    #expect(key("kind") == .text("pod"))
    #expect(key("port") == .number(80))
    #expect(key("forwardPort") == .number(8080))
    #expect(key("protocol") == .text("http"))
    #expect(key("status") == .text("Active"))
    #expect(key("address") == nil)
  }

  @Test func theStatusIsGreenWhenActiveAndSoftRedWhenDisabled() {
    #expect(ForwardedPort.Status.active.tone == .ok)
    #expect(ForwardedPort.Status.disabled.tone == .softError)
  }

  @Test func theMenuOfARunningForwardOffersOpenEditStopAndDelete() async {
    let rig = ServiceRig()
    let store = rig.service.store(for: rig.context)
    let actions = PortForwardActions(
      service: rig.service, store: store, clusterId: "c1", confirm: rig.context.confirm)
    let forward = await store.add(PortForwardFixtures.forward("web", forwardPort: 8080))
    #expect(actions.items(for: forward).map(\.title) == ["Open", "Edit", "Stop", "Delete"])
  }

  @Test func theMenuOfAStoppedForwardOffersEditStartAndDelete() async {
    let rig = ServiceRig()
    let store = rig.service.store(for: rig.context)
    let actions = PortForwardActions(
      service: rig.service, store: store, clusterId: "c1", confirm: rig.context.confirm)
    let forward = await store.add(PortForwardFixtures.forward("web", status: .disabled))
    #expect(actions.items(for: forward).map(\.title) == ["Edit", "Start", "Delete"])
  }

  @Test func theMenuActionsOpenStopStartAndEditTheForward() async {
    let rig = ServiceRig()
    let store = rig.service.store(for: rig.context)
    let actions = PortForwardActions(
      service: rig.service, store: store, clusterId: "c1", confirm: rig.context.confirm)
    let forward = await store.add(PortForwardFixtures.forward("web", forwardPort: 8080))
    actions.items(for: forward).first { $0.title == "Open" }?.action()
    #expect(rig.openedLinks.map(\.absoluteString) == ["http://localhost:8080"])
    actions.items(for: forward).first { $0.title == "Edit" }?.action()
    #expect(rig.service.dialog?.forward.name == "web")
    #expect(rig.service.dialog?.openInBrowser == false)
    await actions.stop(forward)
    #expect(store.find(forward)?.status == .disabled)
    await actions.start(forward)
    #expect(store.find(forward)?.status == .active)
  }

  @Test func startingAForwardThatFailsShowsTheError() async {
    let rig = ServiceRig()
    let store = rig.service.store(for: rig.context)
    let actions = PortForwardActions(
      service: rig.service, store: store, clusterId: "c1", confirm: rig.context.confirm)
    let forward = await store.add(PortForwardFixtures.forward("web", forwardPort: 8080, status: .disabled))
    rig.backend.fail("web")
    await actions.start(forward)
    #expect(
      rig.notifications.notifications.first?.spokenText
        == "Error occurred starting port-forward, the local port 8080 may not be available or the pod web may not be reachable"
    )
  }

  @Test func stoppingAForwardThatDoesNotStopShowsTheError() async {
    let rig = ServiceRig()
    let store = rig.service.store(for: rig.context)
    let actions = PortForwardActions(
      service: rig.service, store: store, clusterId: "c1", confirm: rig.context.confirm)
    let forward = await store.add(PortForwardFixtures.forward("web", forwardPort: 8080))
    rig.backend.failStopping("web")
    await actions.stop(forward)
    #expect(
      rig.notifications.notifications.first?.spokenText
        == "Error occurred stopping the port-forward from port 8080. The port-forward may still be active.")
  }

  @Test func aBulkRemoveNamesTheLocalPortOfEachForwardThatDoesNotStop() async {
    let rig = ServiceRig()
    let store = rig.service.store(for: rig.context)
    let actions = PortForwardActions(
      service: rig.service, store: store, clusterId: "c1", confirm: rig.context.confirm)
    let first = await store.add(PortForwardFixtures.forward("a", forwardPort: 8080))
    let second = await store.add(PortForwardFixtures.forward("b", forwardPort: 9090))
    rig.backend.failStopping("b")
    await actions.remove([first, second])
    #expect(
      rig.notifications.notifications.map(\.spokenText)
        == ["Error occurred stopping the port-forward from port 9090. The port-forward may still be active."])
  }

  @Test func deleteAsksToStopForwardingFromTheLocalPortsThenRemoves() async throws {
    let rig = ServiceRig()
    let store = rig.service.store(for: rig.context)
    let actions = PortForwardActions(
      service: rig.service, store: store, clusterId: "c1", confirm: rig.context.confirm)
    let first = await store.add(PortForwardFixtures.forward("a", forwardPort: 8080))
    let second = await store.add(PortForwardFixtures.forward("b", forwardPort: 9090))
    #expect(String(PortForwardActions.removeMessage([first, second]).characters) == "Stop forwarding from 8080, 9090?")
    actions.items(for: first).first { $0.title == "Delete" }?.action()
    let request = try #require(rig.context.confirm.request)
    #expect(request.labelOk == "Remove")
    #expect(String(request.message.characters) == "Stop forwarding from 8080?")
    try await request.ok()
    #expect(store.forwards.map(\.name) == ["b"])
  }

  @Test func theDetailsLinkTheResourceNameForPodsAndServicesOnly() {
    let rig = ServiceRig()
    let pod = PortForwardDetails.link(for: PortForwardFixtures.forward("web"), context: rig.context)
    #expect(pod?.path == "/api/v1/namespaces/default/pods/web")
    let service = PortForwardDetails.link(for: PortForwardFixtures.forward("web", kind: "service"), context: rig.context)
    #expect(service?.path == "/api/v1/namespaces/default/services/web")
    #expect(PortForwardDetails.link(for: PortForwardFixtures.forward("web", kind: "deployment"), context: rig.context) == nil)
  }
}

@MainActor
@Suite struct PortForwardDialogModelTests {
  func model(_ forward: ForwardedPort, isModify: Bool = false) -> PortForwardDialogModel {
    PortForwardDialogModel(
      data: PortForwardDialogData(
        clusterId: "c1", forward: forward, useHttps: forward.protocolName == "https", openInBrowser: true, onClose: {}),
      isModify: isModify)
  }

  @Test func aNewForwardStartsWithARandomPortAndStartLabel() {
    let model = model(PortForwardFixtures.forward())
    #expect(model.portText == "")
    #expect(model.desiredPort == 0)
    #expect(model.submitLabel == "Start")
    #expect(model.address == "localhost")
    #expect(model.openInBrowser)
    #expect(!model.useHttps)
  }

  @Test func aForwardWithALocalPortOffersToModifyIt() {
    let model = model(PortForwardFixtures.forward(forwardPort: 8080, protocolName: "https"))
    #expect(model.portText == "8080")
    #expect(model.submitLabel == "Modify")
    #expect(model.useHttps)
    #expect(self.model(PortForwardFixtures.forward(), isModify: true).submitLabel == "Modify")
  }

  @Test func acceptsPortsFromZeroTo65535Only() {
    let model = model(PortForwardFixtures.forward())
    for (text, port) in [("0", 0), ("1", 1), (" 8080 ", 8080), ("65535", 65535), ("", 0)] {
      model.portText = text
      #expect(model.desiredPort == port, "\(text)")
    }
    for text in ["65536", "-1", "80a", "1.5", "٣"] {
      model.portText = text
      #expect(model.desiredPort == nil, "\(text)")
      #expect(!model.isValid)
    }
  }
}
