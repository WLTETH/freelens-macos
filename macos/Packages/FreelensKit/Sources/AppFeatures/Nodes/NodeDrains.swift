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
  private(set) var lines: [NodeDrainLine] = []
  private(set) var state = State.running
  @ObservationIgnored fileprivate var task: Task<Void, Never>?

  init(clusterId: String, node: String) {
    self.clusterId = clusterId
    self.node = node
  }

  var title: String { "Drain: \(node)" }
  var isRunning: Bool { state == .running }

  fileprivate func append(_ line: NodeDrainLine) { lines.append(line) }
  fileprivate func finish(_ state: State) { self.state = state }
}

/// The drains that run in this run of the app, by cluster and node (`nodeDrainsInjectable`), and the one
/// whose progress shows.
@MainActor
@Observable
final class NodeDrains {
  static let shared = NodeDrains()

  /// The drain whose progress the sheet shows.
  var shown: NodeDrainSession?
  /// The random identifier of this installation of Freelens, which the mark of a drain carries.
  private(set) var installationId: String?
  /// Where the sheet shows; only one host presents it.
  let hosts = SheetHosts()

  private var running: [String: NodeDrainSession] = [:]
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

  // MARK: Start and stop

  /// Starts the drain of a node and shows its progress. A node that this run already drains shows its
  /// progress instead.
  @discardableResult
  func start(node: String, context: ResourceContext, sleep: (@Sendable (Duration) async throws -> Void)? = nil)
    -> NodeDrainSession?
  {
    let key = Self.key(context.clusterId, node)
    if let existing = running[key] {
      shown = existing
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
    shown = session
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

  /// Closing the sheet of a drain that runs stops it, as closing its tab stops kubectl.
  func close(_ session: NodeDrainSession) {
    if session.isRunning { session.task?.cancel() }
    if shown === session { shown = nil }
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

// MARK: Progress sheet

/// The progress of a drain: what kubectl would print, and Stop and Close.
struct NodeDrainSheet: View {
  let session: NodeDrainSession
  let drains: NodeDrains

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack {
        Text(session.title)
          .font(.headline)
        Spacer()
        statusLabel
      }
      ScrollViewReader { proxy in
        ScrollView {
          LazyVStack(alignment: .leading, spacing: 2) {
            ForEach(Array(session.lines.enumerated()), id: \.offset) { index, line in
              Text(line.text)
                .font(.system(.body, design: .monospaced))
                .foregroundStyle(line.isError ? AnyShapeStyle(StatusTone.error.text) : AnyShapeStyle(.primary))
                .frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled)
                .id(index)
            }
          }
          .padding(8)
        }
        .onChange(of: session.lines.count) {
          proxy.scrollTo(session.lines.count - 1, anchor: .bottom)
        }
      }
      .frame(minWidth: 560, minHeight: 260)
      .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
      .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.separator))
      .accessibilityLabel("Output of the drain")
      HStack {
        if session.isRunning {
          Button("Stop draining") { session.task?.cancel() }
        }
        Spacer()
        Button(session.isRunning ? "Close and stop" : "Close") { drains.close(session) }
          .keyboardShortcut(.cancelAction)
          .help(session.isRunning ? "Closing stops the drain" : "")
      }
    }
    .padding(20)
  }

  @ViewBuilder
  private var statusLabel: some View {
    switch session.state {
    case .running:
      HStack(spacing: 6) {
        ProgressView().controlSize(.small)
        Text("Draining")
      }
    case .drained:
      Label("Drained", systemImage: "checkmark.circle")
        .foregroundStyle(StatusTone.success.text)
    case .stopped:
      Label("Stopped", systemImage: "stop.circle")
    case .failed:
      Label("Failed", systemImage: "exclamationmark.triangle")
        .foregroundStyle(StatusTone.error.text)
    }
  }
}

extension View {
  /// The sheet of the drain that shows, on the view that hosts the sheets of the nodes.
  func nodeDrainSheet(_ drains: NodeDrains = .shared) -> some View {
    modifier(
      SheetHost(hosts: drains.hosts, item: Binding { drains.shown } set: { drains.shown = $0 }) { session in
        NodeDrainSheet(session: session, drains: drains)
      })
  }
}
