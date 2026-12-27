/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Observation
import SwiftUI
import os

/// The port of a pod or a service that a row of the details offers to forward.
struct PortForwardTarget: Hashable, Sendable {
  /// `pod` or `service`.
  var kind: String
  var namespace: String
  var name: String
  var port: Int
  /// The name of the port, which tells http from https.
  var portName: String?

  /// The forward this port starts (`predictProtocol` gives its protocol).
  func forward(localPort: Int) -> ForwardedPort {
    ForwardedPort(
      kind: kind, namespace: namespace, name: name, port: port, forwardPort: localPort,
      protocolName: ForwardedPort.predictProtocol(portName))
  }
}

/// What a row of a port knows about its forward (`PodContainerPort` and `ServicePortComponent`).
@MainActor
@Observable
final class PortForwardPortModel {
  private(set) var isWaiting = false
  /// The local port the sidecar reports for the forward, 0 before it knows one.
  private(set) var forwardPort = 0
  /// Whether the forward is in the list of the cluster.
  private(set) var isPortForwarded = false
  /// Whether it runs.
  private(set) var isActive = false

  let target: PortForwardTarget
  @ObservationIgnored private let service: PortForwardService
  @ObservationIgnored private let context: ResourceContext
  private static let logger = Logger(subsystem: "app.freelens", category: "PortForwardPort")

  init(target: PortForwardTarget, context: ResourceContext) {
    self.target = target
    self.context = context
    service = context.resources.portForwards
  }

  private var store: PortForwardStore { service.store(for: context) }
  private var navigate: @MainActor () -> Void { { [context] in context.navigate(toPage: PortForwardService.pagePath) } }

  /// The text of the button.
  var buttonTitle: String {
    isPortForwarded ? (isActive ? "Stop/Remove" : "Remove") : "Forward..."
  }

  /// Asks the sidecar about the forward (`checkExistingPortForwarding`). A forward that is not in the
  /// list is none; a sidecar that does not answer leaves the state as it was.
  func check() async {
    await store.load()
    do {
      guard let state = try await store.currentState(of: target.forward(localPort: forwardPort)) else { return }
      forwardPort = state.forwardPort
      isPortForwarded = true
      isActive = state.status == .active
    } catch {
      isPortForwarded = false
      isActive = false
    }
  }

  /// A click on the port: starts the forward and opens it in the browser (`portForward`).
  func openInBrowser() async {
    let store = store
    var forward = target.forward(localPort: forwardPort)
    isWaiting = true
    defer { isWaiting = false }
    let count = store.forwards.count
    if !isPortForwarded {
      forward = await store.add(forward)
    } else if !isActive {
      forward = (try? await store.start(forward)) ?? forward
    } else if let current = store.find(forward) {
      // The forward runs: open it as the list has it, with the protocol and the address it was given.
      forward = current
    }
    if forward.status == .active {
      forwardPort = forward.forwardPort
      service.open(forward)
      if count == 0 { service.aboutPortForwarding(navigate: navigate) }
    } else {
      service.notifyError(PortForwardService.startFailedMessage(forward, port: false), navigate: navigate)
    }
    await check()
  }

  /// The button: removes a forward that exists, else opens the dialog (`portForwardAction`).
  func buttonPressed() async {
    if isPortForwarded {
      await stopAndRemove()
    } else {
      service.openDialog(
        clusterId: context.clusterId, forward: target.forward(localPort: forwardPort), openInBrowser: true,
        onClose: { [weak self] in
          guard let self else { return }
          Task { await self.check() }
        })
    }
  }

  private func stopAndRemove() async {
    isWaiting = true
    defer { isWaiting = false }
    let removal = await store.remove(target.forward(localPort: forwardPort))
    if removal.stopFailed {
      service.notifications?.showError(
        "Error occurred stopping the port-forward from port \(forwardPort). The port-forward may still be active.")
    }
    await check()
    forwardPort = 0
  }
}

/// A port of a pod or a service, with the button that forwards it. A click on the text forwards the
/// port and opens it in the browser; the button opens the dialog, or stops and removes the forward.
struct PortForwardPortRow: View {
  let text: String
  let target: PortForwardTarget
  let context: ResourceContext
  /// Changes when the object does, so that the row asks the sidecar again.
  let refresh: String?

  @State private var model: PortForwardPortModel

  init(text: String, target: PortForwardTarget, context: ResourceContext, refresh: String? = nil) {
    self.text = text
    self.target = target
    self.context = context
    self.refresh = refresh
    _model = State(initialValue: PortForwardPortModel(target: target, context: context))
  }

  var body: some View {
    let store = context.resources.portForwards.store(for: context)
    HStack {
      Button {
        Task { await model.openInBrowser() }
      } label: {
        Text(text)
      }
      .buttonStyle(.plain)
      .help("Open in a browser")
      .disabled(model.isWaiting)
      Button(model.buttonTitle) {
        Task { await model.buttonPressed() }
      }
      .buttonStyle(.borderedProminent)
      .controlSize(.small)
      .disabled(model.isWaiting)
      if model.isWaiting { ProgressView().controlSize(.small) }
    }
    .task(id: PortRefresh(refresh: refresh, revision: store.revision)) { await model.check() }
  }

  private struct PortRefresh: Hashable {
    var refresh: String?
    var revision: Int
  }
}
