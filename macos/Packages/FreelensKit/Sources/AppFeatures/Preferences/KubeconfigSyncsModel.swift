/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Observation
import SidecarClient

/// What a synced path is.
enum KubeconfigSyncKind: String, Equatable {
  case file, folder, unknown
}

/// The synced kubeconfig files and folders of the Kubernetes preferences (`kubeconfig-sync.tsx`).
///
/// The list asks main what each path is when it opens. A change writes every entry with its kind
/// as `type`, as the Electron list does.
@MainActor
@Observable
final class KubeconfigSyncsModel {
  struct Entry: Equatable, Identifiable {
    var filePath: String
    var kind: KubeconfigSyncKind
    var id: String { filePath }
  }

  /// The entries, or `nil` while main has not said what they are.
  private(set) var entries: [Entry]?

  @ObservationIgnored weak var preferences: PreferencesModel?

  /// Asks main what each synced path is.
  func load() async {
    guard let preferences else { return }
    let paths = preferences.preferences.syncKubeconfigEntries.map(\.filePath)
    entries = await discover(paths)
  }

  /// Adds paths the user picked, or updates their kind when they are in the list already.
  func add(_ paths: [String]) async {
    let discovered = await discover(paths)
    var list = entries ?? []
    for entry in discovered {
      if let index = list.firstIndex(where: { $0.filePath == entry.filePath }) {
        list[index] = entry
      } else {
        list.append(entry)
      }
    }
    save(list)
  }

  func remove(_ filePath: String) {
    guard var list = entries else { return }
    list.removeAll { $0.filePath == filePath }
    save(list)
  }

  private func save(_ list: [Entry]) {
    entries = list
    preferences?.change(
      .syncKubeconfigEntries(list.map { KubeconfigSyncEntry(filePath: $0.filePath, rest: ["type": .string($0.kind.rawValue)]) }))
  }

  private func discover(_ paths: [String]) async -> [Entry] {
    var result: [Entry] = []
    for path in paths {
      result.append(Entry(filePath: path, kind: await kind(of: path)))
    }
    return result
  }

  /// What main finds at `path`, following symlinks.
  private func kind(of path: String) async -> KubeconfigSyncKind {
    guard let messaging = preferences?.messaging,
      let answer = try? await messaging.request(PreferencesChannels.pathKind, payload: .string(path))
    else { return .unknown }
    switch answer["kind"]?.stringValue {
    case "file": return .file
    case "directory": return .folder
    default: return .unknown
    }
  }
}
