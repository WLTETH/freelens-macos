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
import os

/// The state of the clusters in the window: what main says of each cluster, the connection of the
/// cluster that is open, and the session with the pages' stores. It does what `ClusterView` and
/// `ClusterStatus` do in the Electron app.
@MainActor
@Observable
public final class ClusterFrameModel {
  /// The state of each cluster, as main last sent it.
  public private(set) var states: [String: ClusterState] = [:]
  /// What the cluster store says of each cluster.
  public private(set) var records: [String: ClusterRecord] = [:]
  /// What main said while it connected each cluster, as `ClusterStatus` shows it.
  public private(set) var connectionOutput: [String: [ClusterConnectionUpdate]] = [:]
  /// The clusters that the user asked to reconnect and that have not answered yet.
  public private(set) var reconnecting: Set<String> = []
  /// Grows each time the connection to the sidecar starts or ends, for views of its stores.
  public private(set) var connectionGeneration = 0
  /// The items that the user saved the order of: `clusterPageMenuOrder` of the preferences.
  public var savedMenuOrder: [String: Double] = [:]

  /// Opens the object a warning of the overview is about. The features that show the details of
  /// an object provide it; the overview only names the object.
  @ObservationIgnored public var openObject: @MainActor (ClusterIssueTarget, String) -> Void = { _, _ in }
  /// Opens the settings of a cluster at a tab, such as `proxy`.
  @ObservationIgnored public var openEntitySettings: @MainActor (String, String?) -> Void = { _, _ in }
  /// Blocks of the overview that follow the information strip and come before the warnings, such as
  /// the metrics. They show only where `showsMetrics` says so.
  @ObservationIgnored public var overviewBlocks: [ClusterOverviewBlock] = []
  /// Whether the overview of a cluster shows its metrics blocks, which need a Prometheus
  /// (`enabledMetricsInjectable`). Without it, the overview shows the warnings alone.
  @ObservationIgnored public var showsMetrics: @MainActor (String) -> Bool = { _ in false }

  private static let logger = Logger(subsystem: "app.freelens", category: "ClusterFrame")

  @ObservationIgnored private weak var shell: ShellModel?
  @ObservationIgnored private var messaging: (any ShellMessaging)?
  @ObservationIgnored private var proxy: ProxyClient?
  @ObservationIgnored private var stateTask: Task<Void, Never>?
  @ObservationIgnored private var storeSync: CoreStoreSync?
  @ObservationIgnored private var userStoreSync: CoreStoreSync?
  @ObservationIgnored private var updateTasks: [String: Task<Void, Never>] = [:]
  @ObservationIgnored private var sessions: [String: ClusterSession] = [:]
  @ObservationIgnored private(set) var openedClusterId: String?
  @ObservationIgnored private var pendingOpen: String?
  /// The cluster main was last told is visible. `nil` is none.
  @ObservationIgnored private var announcedCluster: String?
  @ObservationIgnored private var announcement: Task<Void, Never>?
  @ObservationIgnored private let defaults: UserDefaults

  public init(defaults: UserDefaults = .standard) {
    self.defaults = defaults
  }

  // MARK: The window

  /// Follows the page of the window: opening a cluster connects it, as `ClusterView` does when its
  /// route parameter changes, and an unknown cluster goes to the catalog.
  public func attach(to shell: ShellModel) {
    self.shell = shell
    pageChanged()
  }

  private func pageChanged() {
    defer { observePage() }
    guard let shell else { return }

    let clusterId = shell.navigator.current.clusterId
    if clusterId != openedClusterId {
      openedClusterId = clusterId
      pendingOpen = clusterId
    }
    announceVisibleCluster()
    guard let id = pendingOpen else { return }

    if shell.entities[id] != nil {
      guard messaging != nil else { return }
      pendingOpen = nil
      Task { await open(id) }
    } else if !shell.entities.isEmpty {
      // The cluster is not in the catalog, which has been sent.
      pendingOpen = nil
      shell.navigator.navigate(to: .catalog())
    }
  }

  private func observePage() {
    guard let shell else { return }
    withObservationTracking {
      _ = shell.navigator.current
      _ = shell.entities
    } onChange: { [weak self] in
      Task { @MainActor in self?.pageChanged() }
    }
  }

  // MARK: The sidecar

  /// Starts to follow the clusters in main. It ends when `disconnect` is called.
  public func connect(messaging: any ShellMessaging, proxy: ProxyClient?) {
    disconnect()
    self.messaging = messaging
    self.proxy = proxy
    connectionGeneration += 1

    stateTask = Task { [weak self] in
      await self?.followStates(messaging)
    }

    let storeSync = CoreStoreSync(configName: ClusterChannels.clusterStore, messaging: messaging) { [weak self] model in
      self?.applyClusterStore(model)
    }
    self.storeSync = storeSync
    let userStoreSync = CoreStoreSync(configName: "lens-user-store", messaging: messaging) { [weak self] model in
      self?.applyUserStore(model)
    }
    self.userStoreSync = userStoreSync
    Task {
      for sync in [storeSync, userStoreSync] {
        do {
          try await sync.start()
        } catch {
          Self.logger.error(
            "Could not load \(sync.configName, privacy: .public): \(String(describing: error), privacy: .public)")
        }
      }
    }
    pageChanged()
  }

  public func disconnect() {
    stateTask?.cancel()
    stateTask = nil
    for task in updateTasks.values { task.cancel() }
    updateTasks.removeAll()
    let syncs = [storeSync, userStoreSync].compactMap { $0 }
    storeSync = nil
    userStoreSync = nil
    Task { for sync in syncs { await sync.stop() } }
    for session in sessions.values { session.stop() }
    sessions.removeAll()
    messaging = nil
    proxy = nil
    states = [:]
    records = [:]
    connectionOutput = [:]
    reconnecting = []
    connectionGeneration += 1
    // The sidecar that comes next gets the open cluster connected again.
    openedClusterId = nil
    announcedCluster = nil
    announcement = nil
  }

  private func followStates(_ messaging: any ShellMessaging) async {
    do {
      // Listen before asking, so that a change after the question is not lost.
      let changes = try await messaging.messages(on: ClusterChannels.stateSync)
      let initial = Task { [weak self] in
        do {
          let answer = try await messaging.request(ClusterChannels.initialStates, payload: .null)
          self?.applyInitialStates(answer)
        } catch {
          Self.logger.error("Could not load the cluster states: \(String(describing: error), privacy: .public)")
        }
      }
      for try await change in changes {
        applyStateChange(change)
      }
      initial.cancel()
    } catch {
      Self.logger.error("The cluster states stopped: \(String(describing: error), privacy: .public)")
    }
  }

  /// The states main sends at the start. A change that arrived first is newer, and stays.
  func applyInitialStates(_ payload: JSONValue) {
    guard case .array(let items) = payload else { return }
    for item in items {
      guard let id = item["clusterId"]?.stringValue, let state = item["state"], states[id] == nil else { continue }
      states[id] = ClusterState(json: state)
    }
  }

  func applyStateChange(_ payload: JSONValue) {
    guard let id = payload["clusterId"]?.stringValue, let state = payload["state"] else { return }
    let next = ClusterState(json: state)
    guard states[id] != next else { return }
    states[id] = next
    syncSelection(of: id)
    // The status shown while connecting goes away with the connection.
    if next.isReady { connectionOutput[id] = nil }
    announceVisibleCluster()
  }

  /// Tells main which cluster the window shows, as `ClusterFrameHandler` does: the cluster counts
  /// as visible once it is ready, which makes main mark its entity active. A change goes through
  /// `null` first, and leaving the cluster view sends `null`. The messages go out in order.
  private func announceVisibleCluster() {
    guard let messaging else { return }
    // Like `ClusterFrameHandler`: a cluster that stops being ready stays announced, as the view
    // stays; only leaving the view or opening another cluster that is not ready sends `null`.
    let visible: String?
    if let opened = openedClusterId {
      visible = opened == announcedCluster || isReady(opened) ? opened : nil
    } else {
      visible = nil
    }
    guard visible != announcedCluster else { return }
    var payloads: [JSONValue] = []
    if announcedCluster != nil, visible != nil { payloads.append(.null) }
    payloads.append(visible.map(JSONValue.string) ?? .null)
    announcedCluster = visible

    let previous = announcement
    announcement = Task {
      await previous?.value
      for payload in payloads {
        do {
          try await messaging.send(message: ClusterChannels.visibility, payload: payload)
        } catch {
          Self.logger.error("Could not send the visible cluster: \(String(describing: error), privacy: .public)")
        }
      }
    }
  }

  func applyClusterStore(_ model: JSONValue) {
    guard case .array(let clusters) = model["clusters"] else {
      records = [:]
      return
    }
    var next: [String: ClusterRecord] = [:]
    for json in clusters {
      if let record = ClusterRecord(json: json) { next[record.id] = record }
    }
    records = next
    for (id, record) in next { sessions[id]?.selection.accessibleNamespaces = record.accessibleNamespaces }
  }

  func applyUserStore(_ model: JSONValue) {
    var order: [String: Double] = [:]
    if case .object(let saved)? = model["preferences"]?["clusterPageMenuOrder"] {
      for (key, value) in saved {
        if case .number(let number) = value { order[key] = number }
      }
    }
    savedMenuOrder = order
  }

  // MARK: Connecting

  /// The state of a cluster. A cluster main has not described is not connected.
  public func state(of clusterId: String) -> ClusterState {
    states[clusterId] ?? ClusterState()
  }

  public func isReady(_ clusterId: String) -> Bool { state(of: clusterId).isReady }

  /// What the cluster is called: the entity of the catalog, else its record.
  public func name(of clusterId: String) -> String {
    shell?.entities[clusterId]?.name ?? records[clusterId]?.name ?? clusterId
  }

  /// Connects a cluster that the window opened, and listens to what main says about it.
  func open(_ clusterId: String) async {
    await followConnectionUpdates(of: clusterId)
    do {
      try await activate(clusterId, force: false)
    } catch {
      Self.logger.error(
        "Could not connect \(clusterId, privacy: .public): \(String(describing: error), privacy: .public)")
    }
  }

  private func followConnectionUpdates(of clusterId: String) async {
    guard let messaging, updateTasks[clusterId] == nil else { return }
    do {
      let updates = try await messaging.messages(on: ClusterChannels.connectionUpdate(clusterId))
      updateTasks[clusterId] = Task { [weak self] in
        do {
          for try await event in updates {
            guard let update = ClusterConnectionUpdate(event: event) else {
              Self.logger.warning("Got an invalid connection update for \(clusterId, privacy: .public)")
              continue
            }
            self?.connectionOutput[clusterId, default: []].append(update)
          }
        } catch {}
      }
    } catch {
      Self.logger.error("Could not follow \(clusterId, privacy: .public): \(String(describing: error), privacy: .public)")
    }
  }

  func activate(_ clusterId: String, force: Bool) async throws {
    guard let messaging else { return }
    _ = try await messaging.request(
      ClusterChannels.activate, payload: ["clusterId": .string(clusterId), "force": .bool(force)])
  }

  /// `reconnect` of `ClusterStatus`: forgets the output, connects again by force, and shows an
  /// error of the request as one more line.
  public func reconnect(_ clusterId: String) async {
    connectionOutput[clusterId] = []
    reconnecting.insert(clusterId)
    defer { reconnecting.remove(clusterId) }
    await followConnectionUpdates(of: clusterId)
    do {
      try await activate(clusterId, force: true)
    } catch {
      connectionOutput[clusterId, default: []].append(ClusterConnectionUpdate(message: String(describing: error), level: .error))
    }
  }

  /// Whether the status has an error or a warning, which makes it offer Reconnect.
  public func hasErrorsOrWarnings(_ clusterId: String) -> Bool {
    (connectionOutput[clusterId] ?? []).contains { $0.level != .info }
  }

  // MARK: The session

  /// The session of a cluster, once the sidecar is connected. A session lasts until the
  /// connection to the sidecar ends.
  public func session(for clusterId: String) -> ClusterSession? {
    if let session = sessions[clusterId] { return session }
    guard let proxy else { return nil }
    let client = KubeClient(transport: ProxyKubeTransport(proxy: proxy, clusterId: clusterId))
    let selection = NamespaceSelection(clusterId: clusterId, defaults: defaults)
    let state = state(of: clusterId)
    selection.allowedNamespaces = state.allowedNamespaces
    selection.isGlobalWatchEnabled = state.isGlobalWatchEnabled
    selection.accessibleNamespaces = records[clusterId]?.accessibleNamespaces ?? []
    let session = ClusterSession(clusterId: clusterId, client: client, selection: selection)
    sessions[clusterId] = session
    session.start()
    return session
  }

  /// The address of the API server, which main reads from the kubeconfig. `nil` when main has no
  /// answer.
  public func apiServerURL(of clusterId: String) async -> String? {
    guard let messaging else { return nil }
    let answer = try? await messaging.request(ClusterChannels.apiUrl, payload: .string(clusterId))
    return answer?.stringValue
  }

  /// Puts what main says about the namespaces into the selection of a cluster.
  func syncSelection(of clusterId: String) {
    guard let session = sessions[clusterId] else { return }
    let state = state(of: clusterId)
    session.selection.allowedNamespaces = state.allowedNamespaces
    session.selection.isGlobalWatchEnabled = state.isGlobalWatchEnabled
  }
}

/// A block of the cluster overview that a feature adds, such as the metrics.
public struct ClusterOverviewBlock: Identifiable {
  public var id: String
  public var orderNumber: Double
  public var content: @MainActor (_ clusterId: String) -> AnyView

  public init(id: String, orderNumber: Double, content: @escaping @MainActor (_ clusterId: String) -> AnyView) {
    self.id = id
    self.orderNumber = orderNumber
    self.content = content
  }
}
