/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import DesignSystem
import Foundation
import KubeKit
import Observation
import SidecarClient
import SwiftUI

/// One drain of a node, with what it wrote (the terminal tab `Drain: <node>` of the Electron app).
@MainActor
@Observable
final class NodeDrainSession: Identifiable {
  enum State: Equatable {
    case running
    case drained
    case stopped
    case failed
  }

  let id = UUID()
  let clusterId: String
  let node: String
  /// The tab of the dock that shows the drain.
  @ObservationIgnored fileprivate(set) var tabId: String?
  private(set) var lines: [NodeDrainLine] = []
  private(set) var state = State.running
  @ObservationIgnored fileprivate var task: Task<Void, Never>?

  init(clusterId: String, node: String) {
    self.clusterId = clusterId
    self.node = node
  }

  var title: String { "Drain: \(node)" }
  var isRunning: Bool { state == .running }

  /// Ctrl+C for this drain.
  func stop() { task?.cancel() }

  fileprivate func append(_ line: NodeDrainLine) { lines.append(line) }
  fileprivate func finish(_ state: State) { self.state = state }
}

/// The drains of this run of the app, by cluster and node (`nodeDrainsInjectable`). Each one shows
/// in a tab of the dock.
@MainActor
@Observable
final class NodeDrains {
  static let shared = NodeDrains()

  /// The docks that show the drains. The dock sets it.
  @ObservationIgnored weak var docks: DockCenter?
  /// The random identifier of this installation of Freelens, which the mark of a drain carries.
  private(set) var installationId: String?
  private var running: [String: NodeDrainSession] = [:]
  /// The drains by the tab that shows them, also the ones that ended.
  private var tabs: [String: NodeDrainSession] = [:]
  @ObservationIgnored private var cleaned: Set<String> = []

  init() {}

  static func key(_ clusterId: String, _ node: String) -> String { "\(clusterId):\(node)" }

  func session(clusterId: String, node: String) -> NodeDrainSession? {
    running[Self.key(clusterId, node)]
  }

  /// Reads the installation id from main, once.
  func loadInstallationId(_ messaging: (any ShellMessaging)?) async {
    guard installationId == nil, let messaging else { return }
    if let answer = try? await messaging.request("installation-id", payload: .null), let id = answer.stringValue,
      !id.isEmpty
    {
      installationId = id
    }
  }

  func setInstallationId(_ id: String) { installationId = id }

  func session(tabId: String) -> NodeDrainSession? { tabs[tabId] }

  // MARK: Start and stop

  /// Starts the drain of a node in a new tab of the dock. A node that this run already drains shows its
  /// tab instead.
  @discardableResult
  func start(node: String, context: ResourceContext, sleep: (@Sendable (Duration) async throws -> Void)? = nil)
    -> NodeDrainSession?
  {
    let key = Self.key(context.clusterId, node)
    let dock = docks?.store(for: context.clusterId)
    if let existing = running[key], existing.task?.isCancelled != true {
      if let tabId = existing.tabId {
        dock?.selectTab(tabId)
        dock?.open()
      }
      return existing
    }
    guard let installationId else {
      context.resources.notifications?.showError("Cannot drain \(node): the installation of Freelens is not known.")
      return nil
    }
    let session = NodeDrainSession(clusterId: context.clusterId, node: node)
    var drainer = NodeDrainer(client: context.session.client, installationId: installationId)
    if let sleep { drainer.sleep = sleep }
    let notifications = context.resources.notifications
    running[key] = session
    let tab = dock?.createTab(
      kind: "terminal", title: session.title,
      extra: [
        "nodeDrain": .object([
          "node": .string(node), "requestedAt": .number((Date().timeIntervalSince1970 * 1000).rounded()),
        ])
      ])
    if let tab {
      session.tabId = tab.id
      tabs[tab.id] = session
    }
    session.task = Task { [weak self, drainer] in
      do {
        try await drainer.drain(node: node) { line in session.append(line) }
        session.finish(.drained)
      } catch is CancellationError {
        session.append(NodeDrainLine(text: "Drain of \(node) stopped."))
        session.finish(.stopped)
      } catch {
        let text = (error as? NodeDrainError)?.description ?? NodeDrainer.message(error)
        session.append(NodeDrainLine(text: text, isError: true))
        notifications?.showError("Failed to drain node \(node): \(text)")
        session.finish(.failed)
      }
      if self?.running[key] === session { self?.running[key] = nil }
    }
    return session
  }

  /// `stopDrain`: Ctrl+C for the drain of this run; for a mark with no drain behind it, the mark goes.
  func stop(node: String, context: ResourceContext) async {
    if let session = running[Self.key(context.clusterId, node)] {
      session.task?.cancel()
      return
    }
    guard let installationId else { return }
    await NodeDrainer(client: context.session.client, installationId: installationId).unmark(node: node)
  }

  /// The terminals of a cluster that disconnects end, so its drains stop, and their tabs say that the
  /// drain has ended.
  func clusterDisconnected(_ clusterId: String) {
    for (tabId, session) in tabs where session.clusterId == clusterId { tabClosed(tabId) }
    for (key, session) in running where session.clusterId == clusterId {
      session.stop()
      running[key] = nil
    }
  }

  /// Closing the tab of a drain that runs stops it, as it stops kubectl.
  func tabClosed(_ tabId: String) {
    tabs.removeValue(forKey: tabId)?.task?.cancel()
  }

  /// `unmarkStale`: removes the marks of this installation that no drain of this run stands behind, left by
  /// an app that was killed. Once for each cluster.
  func unmarkStale(nodes: [Node], context: ResourceContext) async {
    guard let installationId, cleaned.insert(context.clusterId).inserted else { return }
    let drainer = NodeDrainer(client: context.session.client, installationId: installationId)
    for node in nodes where NodeDrainMark.owner(of: node) == installationId {
      if running[Self.key(context.clusterId, node.name)] == nil { await drainer.unmark(node: node.name) }
    }
  }
}

/// Tells which of the views that can present a sheet does it, so that two views do not present the
/// same one. The page of a kind and the details panel of its objects both host the sheets of the actions
/// of the kind, and the panel opens over any page.
@MainActor
@Observable
final class SheetHosts {
  private(set) var ids: [UUID] = []

  func mount(_ id: UUID) { if !ids.contains(id) { ids.append(id) } }
  func unmount(_ id: UUID) { ids.removeAll { $0 == id } }
  func isActive(_ id: UUID) -> Bool { ids.first == id }
}

/// Presents `content` as a sheet on the view while this view is the one that hosts the sheets.
struct SheetHost<Item: Identifiable, Sheet: View>: ViewModifier {
  let hosts: SheetHosts
  let item: Binding<Item?>
  @ViewBuilder let sheet: (Item) -> Sheet
  @State private var id = UUID()

  func body(content: Content) -> some View {
    content
      .onAppear { hosts.mount(id) }
      .onDisappear { hosts.unmount(id) }
      .sheet(
        item: Binding {
          hosts.isActive(id) ? item.wrappedValue : nil
        } set: {
          item.wrappedValue = $0
        }, content: sheet)
  }
}
