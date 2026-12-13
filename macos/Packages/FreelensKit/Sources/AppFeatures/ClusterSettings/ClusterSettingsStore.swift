/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation
import Observation
import SidecarClient
import os

/// The cluster store of the Electron main process, `lens-cluster-store`, kept in step with main
/// the way the frame of the Electron app keeps it: it loads the state, follows each change of
/// main, and sends each change of the settings back. Main writes the file.
@MainActor
@Observable
public final class ClusterSettingsStore {
  nonisolated public static let configName = "lens-cluster-store"

  public private(set) var model = ClusterStoreModel()
  /// Whether main has sent the state at least once.
  public private(set) var isLoaded = false

  @ObservationIgnored private var sync: CoreStoreSync?
  @ObservationIgnored private var sending: Task<Void, Never>?
  private static let logger = Logger(subsystem: "app.freelens", category: "ClusterSettings")

  public init() {}

  /// Loads the state of the store and follows its changes until `disconnect()`.
  public func connect(to messaging: any ShellMessaging) async {
    disconnect()
    let sync = CoreStoreSync(configName: Self.configName, messaging: messaging) { [weak self] json in
      self?.received(json)
    }
    self.sync = sync
    do {
      try await sync.start()
    } catch {
      Self.logger.error("Could not load the clusters: \(String(describing: error), privacy: .public)")
    }
  }

  public func disconnect() {
    let sync = self.sync
    self.sync = nil
    isLoaded = false
    Task { await sync?.stop() }
  }

  func received(_ json: JSONValue) {
    model = ClusterStoreModel(json: json)
    isLoaded = true
  }

  /// Changes the preferences of a cluster and sends the new state to main.
  public func updatePreferences(of id: String, _ change: (inout ClusterPreferences) -> Void) {
    var next = model
    next.updatePreferences(of: id, change)
    apply(next)
  }

  /// Replaces the accessible namespaces of a cluster and sends the new state to main.
  public func setAccessibleNamespaces(of id: String, _ namespaces: [String]) {
    var next = model
    next.setAccessibleNamespaces(of: id, namespaces)
    apply(next)
  }

  /// Returns once every change made so far has been sent to main.
  public func waitForSends() async {
    while let current = sending {
      await current.value
      // A change made while waiting has replaced the task.
      if sending == current { return }
    }
  }

  private func apply(_ next: ClusterStoreModel) {
    guard next != model else { return }
    model = next
    guard let sync else { return }
    let json = next.json
    // One send after another, so that main sees the changes in the order they were made.
    let previous = sending
    sending = Task {
      await previous?.value
      do {
        try await sync.send(json)
      } catch {
        Self.logger.error("Could not send the clusters: \(String(describing: error), privacy: .public)")
      }
    }
  }
}
