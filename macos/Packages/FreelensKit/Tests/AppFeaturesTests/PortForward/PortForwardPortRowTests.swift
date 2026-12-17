/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation
import Testing

@testable import AppFeatures

@MainActor
@Suite struct PortForwardPortRowTests {
  typealias ServiceRig = PortForwardFixtures.ServiceRig

  static let target = PortForwardTarget(kind: "pod", namespace: "default", name: "web", port: 80, portName: "http")

  func model(_ rig: ServiceRig, target: PortForwardTarget = target) -> PortForwardPortModel {
    PortForwardPortModel(target: target, context: rig.context)
  }

  @Test func theTargetBuildsAForwardWithTheProtocolOfThePortName() {
    #expect(Self.target.forward(localPort: 0).protocolName == "http")
    var https = Self.target
    https.portName = "https"
    #expect(https.forward(localPort: 8443).protocolName == "https")
    #expect(https.forward(localPort: 8443).forwardPort == 8443)
  }

  @Test func withoutAForwardTheButtonSaysForward() async {
    let rig = ServiceRig()
    let model = model(rig)
    await model.check()
    #expect(model.buttonTitle == "Forward...")
    #expect(!model.isPortForwarded)
  }

  @Test func aClickOnThePortForwardsItOpensTheBrowserAndTheButtonSaysStopRemove() async {
    let rig = ServiceRig()
    let model = model(rig)
    await model.openInBrowser()
    #expect(model.buttonTitle == "Stop/Remove")
    #expect(model.isActive)
    #expect(model.forwardPort == 40000)
    #expect(rig.openedLinks.map(\.absoluteString) == ["http://localhost:40000"])
    #expect(rig.notifications.notifications.first?.id == "port-forward-notification")
  }

  @Test func theForwardOfAnHttpsPortOpensWithHttps() async {
    let rig = ServiceRig()
    var target = Self.target
    target.portName = "https"
    await model(rig, target: target).openInBrowser()
    #expect(rig.openedLinks.map(\.absoluteString) == ["https://localhost:40000"])
  }

  @Test func aStoppedForwardSaysRemoveAndAClickStartsItAgain() async throws {
    let rig = ServiceRig()
    let model = model(rig)
    await model.openInBrowser()
    let store = rig.service.store(for: rig.context)
    try await store.stop(Self.target.forward(localPort: 0))
    await model.check()
    #expect(model.buttonTitle == "Remove")
    await model.openInBrowser()
    #expect(model.buttonTitle == "Stop/Remove")
    #expect(rig.openedLinks.count == 2)
  }

  @Test func aClickOnARunningForwardOpensItWithTheProtocolItWasGiven() async throws {
    let rig = ServiceRig()
    let store = rig.service.store(for: rig.context)
    await store.add(PortForwardFixtures.forward("web", port: 80, forwardPort: 8080, protocolName: "https"))
    let model = model(rig)
    await model.check()
    await model.openInBrowser()
    #expect(rig.openedLinks.map(\.absoluteString) == ["https://localhost:8080"])
  }

  @Test func aForwardThatDoesNotStartIsAnErrorAndStaysInTheList() async {
    let rig = ServiceRig()
    rig.backend.fail("web")
    let model = model(rig)
    await model.openInBrowser()
    #expect(rig.openedLinks.isEmpty)
    #expect(
      rig.notifications.notifications.first?.spokenText
        == "Port Forwarding\nError occurred starting port-forward, the local port may not be available or the pod web may not be reachable"
    )
    #expect(model.buttonTitle == "Remove")
  }

  @Test func theButtonStopsAndRemovesAForwardThatExists() async {
    let rig = ServiceRig()
    let model = model(rig)
    await model.openInBrowser()
    await model.buttonPressed()
    #expect(model.buttonTitle == "Forward...")
    #expect(rig.service.store(for: rig.context).forwards.isEmpty)
    #expect(!rig.backend.isRunning("web"))
    #expect(model.forwardPort == 0)
  }

  @Test func theButtonOfAPortWithoutAForwardOpensTheDialogToOpenTheBrowser() async {
    let rig = ServiceRig()
    let model = model(rig)
    await model.buttonPressed()
    #expect(rig.service.dialog?.forward.port == 80)
    #expect(rig.service.dialog?.forward.kind == "pod")
    #expect(rig.service.dialog?.openInBrowser == true)
  }

  @Test func theRowChecksAgainWhenTheDialogCloses() async {
    let rig = ServiceRig()
    let model = model(rig)
    await model.check()
    await model.buttonPressed()
    let dialog = rig.service.dialog!
    await rig.service.submit(dialog, address: "localhost", desiredPort: 8080, useHttps: false, openInBrowser: false)
    await waitUntil { model.isPortForwarded }
    #expect(model.buttonTitle == "Stop/Remove")
    #expect(model.forwardPort == 8080)
  }

  @Test func aSidecarThatDoesNotAnswerLeavesTheState() async {
    let rig = ServiceRig()
    let model = model(rig)
    await model.openInBrowser()
    rig.backend.setUnreachable(true)
    await model.check()
    #expect(model.buttonTitle == "Stop/Remove")
  }

  @Test func aForwardRemovedOnThePageMakesTheRowSayForwardAgain() async {
    let rig = ServiceRig()
    let model = model(rig)
    await model.openInBrowser()
    await rig.service.store(for: rig.context).remove(Self.target.forward(localPort: 0))
    await model.check()
    #expect(model.buttonTitle == "Forward...")
  }
}
