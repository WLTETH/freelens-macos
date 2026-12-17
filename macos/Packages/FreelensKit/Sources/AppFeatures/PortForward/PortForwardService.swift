/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import AppKit
import DesignSystem
import Foundation
import KubeKit
import Observation
import os

/// The dialog of a forward (`PortForwardDialogData`): the forward it is for, and what it starts with.
struct PortForwardDialogData: Identifiable {
  let id = UUID()
  var clusterId: String
  var forward: ForwardedPort
  var useHttps: Bool
  var openInBrowser: Bool
  /// Runs when the dialog closes, whichever way, so that a row checks the forward again.
  var onClose: @MainActor () -> Void
}

/// The port forwards of every cluster: one store for each cluster frame, the dialog that starts and
/// changes a forward, and what the forwards tell the user (the notifications and the browser). It
/// ports the injectables of `renderer/port-forward` of the Electron app.
@MainActor
@Observable
final class PortForwardService {
  /// The page of the forwards, in the path of the cluster.
  static let pagePath = "/port-forwards"

  /// The dialog that shows, for one cluster.
  private(set) var dialog: PortForwardDialogData?

  @ObservationIgnored let notifications: NotificationStore?
  /// The control channel of the sidecar, which keeps the saved forwards. Set when it connects.
  @ObservationIgnored var messaging: (any ShellMessaging)?
  /// Opens a link in the browser of the user. `false` says it failed.
  @ObservationIgnored var openURL: @MainActor (URL) -> Bool = { NSWorkspace.shared.open($0) }
  @ObservationIgnored private let makeBackend: @MainActor (ClusterSession) -> any PortForwardBackend
  @ObservationIgnored private let makePersistence: @MainActor (String, (any ShellMessaging)?) -> any PortForwardPersistence
  @ObservationIgnored private var entries: [String: Entry] = [:]

  private static let logger = Logger(subsystem: "app.freelens", category: "PortForward")

  /// What one cluster frame holds. A new session, after the sidecar connects again, gets a new store:
  /// the forwards of the old sidecar are gone.
  private struct Entry {
    let session: ObjectIdentifier
    let store: PortForwardStore
    let navigate: @MainActor () -> Void
  }

  init(
    notifications: NotificationStore?,
    makeBackend: @escaping @MainActor (ClusterSession) -> any PortForwardBackend = {
      ProxyPortForwardBackend(client: $0.client)
    },
    makePersistence: @escaping @MainActor (String, (any ShellMessaging)?) -> any PortForwardPersistence = {
      clusterId, messaging in
      messaging.map { FrameStoragePersistence(clusterId: clusterId, messaging: $0) } ?? MemoryPortForwardPersistence()
    }
  ) {
    self.notifications = notifications
    self.makeBackend = makeBackend
    self.makePersistence = makePersistence
  }

  // MARK: Stores

  /// The store of the cluster of `context`, made the first time. It starts to read and start the saved
  /// forwards when `activate` runs.
  func store(for context: ResourceContext) -> PortForwardStore {
    let session = ObjectIdentifier(context.session)
    if let entry = entries[context.clusterId], entry.session == session { return entry.store }
    let clusterId = context.clusterId
    let navigate: @MainActor () -> Void = { context.navigate(toPage: Self.pagePath) }
    let store = PortForwardStore(
      backend: makeBackend(context.session), persistence: makePersistence(clusterId, messaging),
      notifyError: { [weak self] message in self?.notifyError(message, navigate: navigate) })
    entries[clusterId] = Entry(session: session, store: store, navigate: navigate)
    return store
  }

  /// Makes the store of the cluster and starts the saved forwards, once.
  func activate(_ context: ResourceContext) async {
    await store(for: context).load()
  }

  /// The store of a cluster whose frame is open, `nil` before.
  func existingStore(clusterId: String) -> PortForwardStore? {
    entries[clusterId]?.store
  }

  // MARK: Notifications

  /// The error of the page (`notifyErrorPortForwarding`), with a button to the page.
  func notifyError(_ message: String, navigate: @escaping @MainActor () -> Void) {
    notifications?.showError(
      message, title: "Port Forwarding", timeout: .seconds(10),
      actions: [NotificationAction("Check Port Forwarding", action: navigate)])
  }

  /// Tells where the forwards are managed, after the first one (`aboutPortForwarding`).
  func aboutPortForwarding(navigate: @escaping @MainActor () -> Void) {
    notifications?.showSuccess(
      "You can manage your port forwards on the Port Forwarding Page.", title: "Port Forwarding",
      timeout: .seconds(10), id: "port-forward-notification",
      actions: [NotificationAction("Go to Port Forwarding", action: navigate)])
  }

  static func startFailedMessage(_ forward: ForwardedPort, port: Bool = true) -> String {
    let local = port ? "the local port \(forward.forwardPort)" : "the local port"
    return "Error occurred starting port-forward, \(local) may not be available or the \(forward.kind) \(forward.name) may not be reachable"
  }

  // MARK: Browser

  /// Opens the forward in the browser (`openPortForward`): only a link of http or https.
  func open(_ forward: ForwardedPort) {
    let address = forward.browserAddress
    guard let url = URL(string: address), ["http", "https"].contains(url.scheme?.lowercased()), openURL(url) else {
      Self.logger.error("failed to open in browser: \(address, privacy: .public)")
      notifications?.showError("Failed to open \(address) in browser")
      return
    }
  }

  // MARK: The dialog

  /// Shows the dialog of a forward (`PortForwardDialogModel.open`).
  func openDialog(
    clusterId: String, forward: ForwardedPort, openInBrowser: Bool = false, onClose: @escaping @MainActor () -> Void = {}
  ) {
    dialog = PortForwardDialogData(
      clusterId: clusterId, forward: forward, useHttps: forward.protocolName == "https", openInBrowser: openInBrowser,
      onClose: onClose)
  }

  func closeDialog() {
    guard let data = dialog else { return }
    dialog = nil
    data.onClose()
  }

  /// The slot of the menus of pods and services: the dialog for a port of an object.
  func openDialog(for object: ResourceObjectRef, port: Int?) {
    guard let port else { return }
    let kind = object.kind == "Service" ? "service" : "pod"
    openDialog(
      clusterId: object.clusterId,
      forward: ForwardedPort(
        kind: kind, namespace: object.namespace ?? "", name: object.name, port: port, protocolName: "http"),
      openInBrowser: true)
  }

  /// Starts or changes the forward of the dialog (`startPortForward`), then closes the dialog. A
  /// forward in the list is changed, as `Modify` does; any other is added.
  func submit(_ data: PortForwardDialogData, address: String, desiredPort: Int, useHttps: Bool, openInBrowser: Bool)
    async
  {
    defer { closeDialog() }
    guard let entry = entries[data.clusterId] else { return }
    let store = entry.store
    var forward = data.forward
    // An empty address listens on localhost, as the sidecar reads a missing one.
    let address = address.trimmingCharacters(in: .whitespaces)
    forward.address = address.isEmpty ? ForwardedPort.defaultAddress : address
    forward.protocolName = useHttps ? "https" : "http"
    let count = store.forwards.count
    var result: ForwardedPort
    if let existing = store.find(forward) {
      do {
        result = try await store.modify(forward, desiredPort: desiredPort)
      } catch {
        Self.logger.error("\(String(describing: error), privacy: .public)")
        return
      }
      if existing.status == .active, result.status == .disabled {
        notifyError(Self.startFailedMessage(result), navigate: entry.navigate)
      }
    } else {
      forward.forwardPort = desiredPort
      result = await store.add(forward)
      if result.status == .disabled {
        notifyError(Self.startFailedMessage(result), navigate: entry.navigate)
      } else if count == 0 {
        aboutPortForwarding(navigate: entry.navigate)
      }
    }
    if result.status == .active, openInBrowser { open(result) }
  }
}
