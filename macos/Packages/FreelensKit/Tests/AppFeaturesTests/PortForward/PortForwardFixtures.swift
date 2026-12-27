/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import DesignSystem
import Foundation
import KubeKit
import SidecarClient
import Synchronization

@testable import AppFeatures

/// A sidecar that runs forwards in memory. A forward whose name is in `failing` does not start; one in
/// `unstoppable` does not stop. It records the calls in order.
final class FakeBackend: PortForwardBackend {
  struct State {
    var running: [String: Int] = [:]
    var calls: [String] = []
    var failing: Set<String> = []
    var unstoppable: Set<String> = []
    var unreachable = false
    var nextPort = 40000
  }

  let state = Mutex(State())

  var calls: [String] { state.withLock { $0.calls } }
  func fail(_ name: String) { state.withLock { _ = $0.failing.insert(name) } }
  func failStopping(_ name: String) { state.withLock { _ = $0.unstoppable.insert(name) } }
  func setUnreachable(_ value: Bool) { state.withLock { $0.unreachable = value } }
  func isRunning(_ name: String) -> Bool { state.withLock { $0.running[name] != nil } }

  struct Failed: Error {}

  func start(_ forward: ForwardedPort) async throws -> Int {
    try state.withLock { state in
      state.calls.append("start \(forward.name):\(forward.port) on \(forward.forwardPort) at \(forward.address)")
      guard !state.failing.contains(forward.name) else { throw Failed() }
      if let port = state.running[forward.name] { return port }
      let port = forward.forwardPort == 0 ? state.nextPort : forward.forwardPort
      if forward.forwardPort == 0 { state.nextPort += 1 }
      state.running[forward.name] = port
      return port
    }
  }

  func stop(_ forward: ForwardedPort) async throws {
    try state.withLock { state in
      state.calls.append("stop \(forward.name):\(forward.port)")
      guard !state.unstoppable.contains(forward.name) else { throw Failed() }
      state.running[forward.name] = nil
    }
  }

  func activePort(of forward: ForwardedPort) async throws -> Int? {
    try state.withLock { state in
      state.calls.append("get \(forward.name):\(forward.port)")
      if state.unreachable { throw Failed() }
      return state.running[forward.name]
    }
  }
}

/// The frame storage of a cluster in main: the two request channels over a state kept in memory.
final class FakeFrameStorage: ShellMessaging {
  let state = Mutex<[String: JSONValue]?>([:])
  let requests = Mutex<[(channel: String, payload: JSONValue)]>([])

  init(_ state: [String: JSONValue]? = [:]) { self.state.withLock { $0 = state } }

  var current: [String: JSONValue]? { state.withLock { $0 } }
  var writes: [JSONValue] { requests.withLock { $0.filter { $0.channel == "write-frame-local-storage" }.map(\.payload) } }

  func request(_ channel: String, payload: JSONValue) async throws -> JSONValue {
    requests.withLock { $0.append((channel, payload)) }
    switch channel {
    case "read-frame-local-storage":
      guard let state = state.withLock({ $0 }) else { return ["callWasSuccessful": false, "error": "unreadable"] }
      return ["callWasSuccessful": true, "response": .object(state)]
    case "write-frame-local-storage":
      if case .object(let new)? = payload["state"] { state.withLock { $0 = new } }
      return ["callWasSuccessful": true]
    default:
      return ["callWasSuccessful": false, "error": "no channel"]
    }
  }

  func send(message channel: String, payload: JSONValue) async throws {}

  func messages(on channel: String) async throws -> AsyncThrowingStream<JSONValue, Error> {
    AsyncThrowingStream { _ in }
  }
}

@MainActor
enum PortForwardFixtures {
  static func forward(
    _ name: String = "web", kind: String = "pod", namespace: String = "default", port: Int = 8080,
    forwardPort: Int = 0, status: ForwardedPort.Status? = nil, protocolName: String? = nil, address: String? = nil
  ) -> ForwardedPort {
    ForwardedPort(
      kind: kind, namespace: namespace, name: name, port: port, forwardPort: forwardPort, protocolName: protocolName,
      status: status, address: address)
  }

  /// A store over a fake backend, with the errors it notified.
  @MainActor
  final class Rig {
    let backend = FakeBackend()
    let persistence: MemoryPortForwardPersistence
    let store: PortForwardStore
    var errors: [String] = []

    init(saved: [ForwardedPort]? = nil) {
      let persistence = MemoryPortForwardPersistence(saved)
      self.persistence = persistence
      var sink: ((String) -> Void)?
      store = PortForwardStore(backend: backend, persistence: persistence, notifyError: { sink?($0) })
      sink = { [unowned self] in errors.append($0) }
    }
  }

  /// The service of a context for cluster `c1`, over a fake backend, with the notifications, the
  /// links it opened and the pages it navigated to.
  @MainActor
  final class ServiceRig {
    let backend = FakeBackend()
    let notifications = NotificationStore()
    let service: PortForwardService
    let context: ResourceContext
    /// Makes the browser refuse the links, as `shell.openExternal` can.
    func refuseLinks() { box.openResult = false }

    init(storage: FakeFrameStorage? = nil) {
      let session = ResourceKitFixtures.session()
      let resources = ClusterResources(
        registrations: ClusterResourcePages.all.flatMap { $0 }, notifications: notifications,
        defaults: ResourceKitFixtures.defaults())
      service = resources.portForwards
      let backend = backend
      service.makeBackend = { _ in backend }
      service.messaging = storage
      let box = Box()
      self.box = box
      context = ResourceContext(
        clusterId: session.clusterId, page: "/pods", session: session,
        frame: ClusterFrameModel(defaults: ResourceKitFixtures.defaults()), resources: resources,
        navigate: { box.navigated.append($0) })
      service.openURL = { [box] url in
        box.opened.append(url)
        return box.openResult
      }
    }

    private final class Box {
      var navigated: [String] = []
      var opened: [URL] = []
      var openResult = true
    }
    private let box: Box
    var openedLinks: [URL] { box.opened }
    var navigatedPages: [String] { box.navigated }
  }
}
