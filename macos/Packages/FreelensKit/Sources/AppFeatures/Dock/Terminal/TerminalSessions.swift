/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation
import Observation
import SidecarClient

/// The shells of the app, by the cluster of the tab, or none for a shell of the terminal page, and the
/// tab. Each cluster numbers its tabs on its own, so the tab id alone does not name one.
@MainActor
final class TerminalSessions {
  static let shared = TerminalSessions()

  private struct Key: Hashable {
    let clusterId: String?
    let tabId: String
  }

  private var sessions: [Key: TerminalSession] = [:]

  /// The session of a tab, which connects when the tab shows for the first time.
  func session(
    clusterId: String?, tabId: String, stored: [String: JSONValue], center: DockCenter
  ) -> TerminalSession {
    let key = Key(clusterId: clusterId, tabId: tabId)
    if let session = sessions[key] { return session }
    let items = TerminalQuery.items(tabId: tabId, stored: stored, standalone: clusterId == nil)
    let channel = TerminalChannel { [weak center] in
      try await Self.open(clusterId: clusterId, tabId: tabId, items: items, shell: center?.shell)
    }
    let session = TerminalSession(channel: channel)
    session.openLink = { [weak center] in center?.shell?.openURL($0) }
    // A tab of a dock closes when its session ends; the terminal page keeps its tab. A broken
    // connection keeps the tab, and the channel connects again. So there is no "Restart session":
    // Electron draws it only for a session that ended cleanly, whose tab it closes at once.
    if let clusterId {
      channel.closed = { [weak center] in center?.store(for: clusterId).closeTab(tabId) }
    }
    sessions[key] = session
    channel.connect()
    return session
  }

  /// Asks main for a one-time token and opens the web socket with it on the pinned proxy.
  private static func open(
    clusterId: String?, tabId: String, items: [(String, String)], shell: ShellModel?
  ) async throws -> any TerminalSocket {
    guard let messaging = shell?.messaging, let proxy = shell?.proxy else { throw TerminalError.notConnected }
    let answer: JSONValue
    if let clusterId {
      answer = try await messaging.request("cluster:shell-api", payload: [.string(clusterId), .string(tabId)])
    } else {
      answer = try await messaging.request("app:standalone-shell-api", payload: .string(tabId))
    }
    guard let token = TerminalQuery.token(answer) else { throw TerminalError.noToken }
    let request = try TerminalQuery.request(proxy: proxy, clusterId: clusterId, items: items, token: token)
    return URLSessionTerminalSocket(session: proxy.session, request: request)
  }

  func close(clusterId: String?, tabId: String) {
    sessions.removeValue(forKey: Key(clusterId: clusterId, tabId: tabId))?.destroy()
  }

  /// The shells of a cluster end when it disconnects; the tabs stay, and connect again when shown.
  func disconnect(clusterId: String) {
    for key in sessions.keys.filter({ $0.clusterId == clusterId }) {
      sessions.removeValue(forKey: key)?.destroy()
    }
  }
}

enum TerminalError: Error {
  case notConnected, noToken
}

/// The themes of the themes directory, for the terminal colors of an imported one.
@MainActor
@Observable
final class TerminalThemes {
  static let shared = TerminalThemes()

  private(set) var imported: JSONValue?
  @ObservationIgnored private var task: Task<Void, Never>?
  @ObservationIgnored private var generation: Int?

  /// Follows the themes of a connection with main.
  func follow(_ shell: ShellModel?) {
    guard let shell, let messaging = shell.messaging, generation != shell.connectionGeneration else { return }
    generation = shell.connectionGeneration
    task?.cancel()
    task = Task { [weak self] in
      // Listen before asking, so that a change after the question is not lost.
      let updates = try? await messaging.messages(on: PreferencesChannels.importedThemesUpdate)
      if let initial = try? await messaging.request(PreferencesChannels.initialImportedThemes, payload: .null) {
        self?.imported = initial
      }
      guard let updates else { return }
      do {
        for try await state in updates { self?.imported = state }
      } catch {}
    }
  }
}
