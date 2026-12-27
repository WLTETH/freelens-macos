/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import DesignSystem
import Foundation
import KubeKit
import SidecarClient
import Synchronization
import Testing

@testable import AppFeatures

/// Answers the routes of the proxy for one forward and records the requests.
final class RouteTransport: KubeTransport {
  private let recorded = Mutex<[KubeRequest]>([])
  private let answers: @Sendable (KubeRequest) -> KubeResponse

  init(_ answers: @escaping @Sendable (KubeRequest) -> KubeResponse) { self.answers = answers }

  var requests: [KubeRequest] { recorded.withLock { $0 } }

  func send(_ request: KubeRequest) async throws -> KubeResponse {
    recorded.withLock { $0.append(request) }
    return answers(request)
  }

  func stream(_ request: KubeRequest) async throws -> KubeStreamResponse {
    let (lines, _) = AsyncThrowingStream<Data, Error>.makeStream()
    return KubeStreamResponse(status: 200, lines: lines)
  }
}

@MainActor
@Suite struct ProxyPortForwardBackendTests {
  func backend(_ transport: RouteTransport) -> ProxyPortForwardBackend {
    ProxyPortForwardBackend(client: KubeClient(transport: transport))
  }

  @Test func startPostsTheForwardToTheRouteOfTheSidecarAndReadsThePort() async throws {
    let transport = RouteTransport { _ in KubeResponse(status: 200, body: Data(#"{"port":43210}"#.utf8)) }
    let port = try await backend(transport).start(
      PortForwardFixtures.forward("web 1", namespace: "shop", port: 80, address: "127.0.0.1,::1"))
    #expect(port == 43210)
    let request = try #require(transport.requests.first)
    #expect(request.method == "POST")
    #expect(
      request.path
        == "/api/pods/port-forward/shop/pod/web%201?port=80&forwardPort=0&address=127.0.0.1%2C%3A%3A1")
  }

  @Test func startThrowsWhenTheSidecarRefusesOrAnswersWithoutAPort() async {
    let refused = RouteTransport { _ in
      KubeResponse(status: 400, body: Data(#"{"message":"Failed to forward port 80 to random port"}"#.utf8))
    }
    await #expect(throws: (any Error).self) { try await backend(refused).start(PortForwardFixtures.forward()) }
    let empty = RouteTransport { _ in KubeResponse(status: 200, body: Data("{}".utf8)) }
    await #expect(throws: PortForwardError.self) { try await backend(empty).start(PortForwardFixtures.forward()) }
  }

  @Test func stopDeletesTheForwardWithItsPorts() async throws {
    let transport = RouteTransport { _ in KubeResponse(status: 200, body: Data(#"{"status":true}"#.utf8)) }
    try await backend(transport).stop(PortForwardFixtures.forward("web", kind: "service", port: 80, forwardPort: 8080))
    let request = try #require(transport.requests.first)
    #expect(request.method == "DELETE")
    #expect(request.path == "/api/pods/port-forward/default/service/web?port=80&forwardPort=8080")
  }

  @Test func activePortReadsThePortAndNullMeansNone() async throws {
    let running = RouteTransport { _ in KubeResponse(status: 200, body: Data(#"{"port":8080}"#.utf8)) }
    #expect(try await backend(running).activePort(of: PortForwardFixtures.forward()) == 8080)
    #expect(running.requests.first?.method == "GET")
    let none = RouteTransport { _ in KubeResponse(status: 200, body: Data(#"{"port":null}"#.utf8)) }
    #expect(try await backend(none).activePort(of: PortForwardFixtures.forward()) == nil)
  }
}

@MainActor
@Suite struct PortForwardServiceTests {
  typealias ServiceRig = PortForwardFixtures.ServiceRig

  func submit(
    _ rig: ServiceRig, _ forward: ForwardedPort, address: String = "localhost", port: Int = 0, https: Bool = false,
    open: Bool = false
  ) async {
    rig.service.openDialog(clusterId: "c1", forward: forward, openInBrowser: open)
    await rig.service.submit(
      rig.service.dialog!, address: address, desiredPort: port, useHttps: https, openInBrowser: open)
  }

  @Test func theStoreOfAClusterIsMadeOnceForASession() {
    let rig = ServiceRig()
    #expect(rig.service.store(for: rig.context) === rig.service.store(for: rig.context))
  }

  @Test func aNewSessionGetsANewStore() {
    let rig = ServiceRig()
    let first = rig.service.store(for: rig.context)
    var other = rig.context
    other = ResourceContext(
      clusterId: "c1", page: "/pods", session: ResourceKitFixtures.session(), frame: rig.context.frame,
      resources: rig.context.resources, navigate: { _ in })
    #expect(rig.service.store(for: other) !== first)
  }

  @Test func startingFromTheDialogAddsTheForwardAndOpensTheBrowserWhenAsked() async {
    let rig = ServiceRig()
    _ = rig.service.store(for: rig.context)
    await submit(rig, PortForwardFixtures.forward("web"), port: 8080, https: true, open: true)
    let store = rig.service.store(for: rig.context)
    #expect(store.forwards.map(\.forwardPort) == [8080])
    #expect(store.forwards.map(\.protocolName) == ["https"])
    #expect(rig.openedLinks.map(\.absoluteString) == ["https://localhost:8080"])
    #expect(rig.service.dialog == nil)
  }

  @Test func theFirstForwardTellsWhereToManageThem() async {
    let rig = ServiceRig()
    _ = rig.service.store(for: rig.context)
    await submit(rig, PortForwardFixtures.forward("web"), port: 8080)
    let note = rig.notifications.notifications.first
    #expect(note?.id == "port-forward-notification")
    #expect(note?.title == "Port Forwarding")
    #expect(note?.status == .ok)
    #expect(note?.timeout == .seconds(10))
    #expect(note?.actions.map(\.title) == ["Go to Port Forwarding"])
    note?.actions.first?.action()
    #expect(rig.navigatedPages == ["/port-forwards"])
  }

  @Test func theSecondForwardTellsNothing() async {
    let rig = ServiceRig()
    _ = rig.service.store(for: rig.context)
    await submit(rig, PortForwardFixtures.forward("a"), port: 8080)
    rig.notifications.remove(id: "port-forward-notification")
    await submit(rig, PortForwardFixtures.forward("b"), port: 8081)
    #expect(rig.notifications.notifications.isEmpty)
  }

  @Test func aForwardThatDoesNotStartIsAnErrorWithAButtonToThePage() async {
    let rig = ServiceRig()
    _ = rig.service.store(for: rig.context)
    rig.backend.fail("web")
    await submit(rig, PortForwardFixtures.forward("web"), port: 8080, open: true)
    let note = rig.notifications.notifications.first
    #expect(note?.status == .error)
    #expect(
      note?.spokenText
        == "Port Forwarding\nError occurred starting port-forward, the local port 8080 may not be available or the pod web may not be reachable"
    )
    #expect(note?.actions.map(\.title) == ["Check Port Forwarding"])
    #expect(rig.openedLinks.isEmpty)
  }

  @Test func theDialogChangesAForwardThatIsInTheList() async {
    let rig = ServiceRig()
    let store = rig.service.store(for: rig.context)
    let forward = await store.add(PortForwardFixtures.forward("web", forwardPort: 8080))
    await submit(rig, forward, address: "127.0.0.1", port: 9090, https: true, open: true)
    #expect(store.forwards.count == 1)
    #expect(store.forwards.first?.forwardPort == 9090)
    #expect(store.forwards.first?.address == "127.0.0.1")
    #expect(store.forwards.first?.protocolName == "https")
    #expect(rig.openedLinks.map(\.absoluteString) == ["https://127.0.0.1:9090"])
  }

  @Test func changingAForwardThatFailsToRestartIsAnError() async {
    let rig = ServiceRig()
    let store = rig.service.store(for: rig.context)
    let forward = await store.add(PortForwardFixtures.forward("web", forwardPort: 8080))
    rig.backend.fail("web")
    await submit(rig, forward, port: 9090)
    #expect(rig.notifications.notifications.first?.status == .error)
  }

  @Test func changingAStoppedForwardDoesNotStartItNorOpenTheBrowser() async {
    let rig = ServiceRig()
    let store = rig.service.store(for: rig.context)
    let forward = await store.add(PortForwardFixtures.forward("web", forwardPort: 8080, status: .disabled))
    await submit(rig, forward, port: 9090, open: true)
    #expect(store.forwards.first?.status == .disabled)
    #expect(rig.openedLinks.isEmpty)
    #expect(rig.notifications.notifications.isEmpty)
  }

  @Test func anEmptyAddressListensOnLocalhost() async {
    let rig = ServiceRig()
    _ = rig.service.store(for: rig.context)
    await submit(rig, PortForwardFixtures.forward("web"), address: "  ", port: 8080)
    #expect(rig.service.store(for: rig.context).forwards.first?.address == "localhost")
  }

  @Test func closingTheDialogRunsItsCloseAction() {
    let rig = ServiceRig()
    var closed = 0
    rig.service.openDialog(clusterId: "c1", forward: PortForwardFixtures.forward(), onClose: { closed += 1 })
    rig.service.closeDialog()
    rig.service.closeDialog()
    #expect(closed == 1)
    #expect(rig.service.dialog == nil)
  }

  @Test func theDialogStartsWithHttpsForAnHttpsForward() {
    let rig = ServiceRig()
    rig.service.openDialog(clusterId: "c1", forward: PortForwardFixtures.forward(protocolName: "https"))
    #expect(rig.service.dialog?.useHttps == true)
    #expect(rig.service.dialog?.openInBrowser == false)
  }

  @Test func theSlotOfTheMenusOpensTheDialogForAPortOfAnObject() {
    let rig = ServiceRig()
    let pod: Pod = NetworkFixtures.object(
      #"{"apiVersion":"v1","kind":"Pod","metadata":{"name":"web-0","namespace":"shop","uid":"u"},"spec":{}}"#)
    let slot = rig.context.actions.portForward
    #expect(slot != nil)
    slot?(ResourceObjectRef(pod, clusterId: "c1"), 8080)
    #expect(rig.service.dialog?.forward.name == "web-0")
    #expect(rig.service.dialog?.forward.namespace == "shop")
    #expect(rig.service.dialog?.forward.kind == "pod")
    #expect(rig.service.dialog?.forward.port == 8080)
    #expect(rig.service.dialog?.openInBrowser == true)
  }

  @Test func opensOnlyHttpAndHttpsLinksAndSaysWhenTheBrowserFails() {
    let rig = ServiceRig()
    rig.service.open(PortForwardFixtures.forward(forwardPort: 8080))
    #expect(rig.openedLinks.map(\.absoluteString) == ["http://localhost:8080"])
    rig.service.open(PortForwardFixtures.forward(forwardPort: 8080, protocolName: "ftp"))
    #expect(rig.openedLinks.count == 1)
    #expect(rig.notifications.notifications.last?.spokenText == "Failed to open ftp://localhost:8080 in browser")
    rig.refuseLinks()
    rig.service.open(PortForwardFixtures.forward(forwardPort: 9090))
    #expect(rig.notifications.notifications.last?.spokenText == "Failed to open http://localhost:9090 in browser")
  }

  @Test func activateStartsTheSavedForwardsOfTheCluster() async {
    let storage = FakeFrameStorage([
      "port_forwards": [
        [
          "kind": "pod", "namespace": "default", "name": "web", "port": 80, "forwardPort": 8080, "protocol": "http",
          "status": "Active", "address": "localhost",
        ]
      ]
    ])
    let rig = ServiceRig(storage: storage)
    await rig.service.activate(rig.context)
    #expect(rig.backend.isRunning("web"))
    #expect(rig.service.store(for: rig.context).forwards.count == 1)
  }

  @Test func theListOfTheForwardsIsSavedInTheStorageOfTheCluster() async {
    let storage = FakeFrameStorage([:])
    let rig = ServiceRig(storage: storage)
    let store = rig.service.store(for: rig.context)
    await store.add(PortForwardFixtures.forward("web", port: 80, forwardPort: 8080))
    await store.flush()
    #expect(storage.current?["port_forwards"]?.arrayValue?.count == 1)
  }
}
