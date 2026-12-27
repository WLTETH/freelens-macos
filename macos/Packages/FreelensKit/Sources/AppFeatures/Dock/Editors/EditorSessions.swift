/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import DesignSystem
import Foundation
import KubeKit
import SidecarClient

/// What the editor tabs keep while other tabs show: their models and their text views, by tab id.
@MainActor
final class EditorSessions {
  static let shared = EditorSessions()

  var edits: [String: EditResourceModel] = [:]
  var creates: [String: CreateResourceModel] = [:]
  var installs: [String: (clusterId: String, model: HelmInstallModel)] = [:]
  var upgrades: [String: (clusterId: String, model: HelmUpgradeModel)] = [:]
  var surfaces: [String: YAMLEditorSurface] = [:]
  private(set) weak var docks: DockCenter?

  func attach(_ docks: DockCenter) {
    self.docks = docks
  }

  func surface(_ tabId: String) -> YAMLEditorSurface {
    if let surface = surfaces[tabId] { return surface }
    let surface = YAMLEditorSurface()
    surfaces[tabId] = surface
    return surface
  }

  /// The settings of the editor in the preferences.
  static func settings(_ resources: ClusterResources?) -> EditorConfiguration {
    EditorConfiguration(stored: resources?.userStore.state?["preferences"]?["editorConfiguration"])
  }

  /// The requests of a cluster, with the client its session has at the time of each.
  func resources(_ context: DockContext) -> RawResources {
    let center = context.center
    let clusterId = context.clusterId
    return RawResources { [weak center] in center?.frame?.session(for: clusterId)?.client }
  }
}

/// The control channel as it is at the time of each request, so that a tab outlives a restart of the
/// sidecar.
struct CurrentShellMessaging: ShellMessaging {
  let current: @Sendable () async -> (any ShellMessaging)?

  private func messaging() async throws -> any ShellMessaging {
    guard let messaging = await current() else { throw HelmError("The sidecar is not connected") }
    return messaging
  }

  func request(_ channel: String, payload: JSONValue) async throws -> JSONValue {
    try await messaging().request(channel, payload: payload)
  }

  func send(message channel: String, payload: JSONValue) async throws {
    try await messaging().send(message: channel, payload: payload)
  }

  func messages(on channel: String) async throws -> AsyncThrowingStream<JSONValue, Error> {
    try await messaging().messages(on: channel)
  }
}
