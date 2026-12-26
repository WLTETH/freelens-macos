/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation
import KubeKit
import SidecarClient

/// The sessions of the logs tabs, by tab id, which keep their lines while other tabs show.
@MainActor
final class LogSessions {
  static let shared = LogSessions()
  static let key = "pod_logs"

  var sessions: [String: LogSession] = [:]
  private var controllers: [String: LogTextController] = [:]

  func controller(_ tabId: String) -> LogTextController {
    if let controller = controllers[tabId] { return controller }
    let controller = LogTextController()
    controllers[tabId] = controller
    return controller
  }

  func drop(_ tabId: String) {
    sessions[tabId] = nil
    controllers[tabId] = nil
  }

  func source(_ context: DockContext) -> LogSource {
    let center = context.center
    let clusterId = context.clusterId
    return LogSource { [weak center] in center?.frame?.session(for: clusterId)?.client }
  }

  func make(_ tabId: String, data: LogTabData, context: DockContext) -> LogSession {
    let session = LogSession(data: data, source: source(context))
    let store = DockTabData.of(Self.key, context: context)
    session.onData = { store.set(tabId, $0.stored) }
    sessions[tabId] = session
    return session
  }
}

/// The logs of pods and of workloads in the dock.
@MainActor
enum LogsDockTab {
  static let kind = "pod-logs"

  static func tabKind(sessions: LogSessions = .shared) -> DockTabKind {
    DockTabKind(
      kind: kind, systemImage: "text.alignleft",
      content: { tab, context in PodLogsView(tab: tab, context: context, sessions: sessions) },
      onClose: { tab, context in
        sessions.drop(tab.id)
        DockTabData.of(LogSessions.key, context: context).set(tab.id, nil)
      },
      isValid: { tab, context in
        // Storage that cannot be read must not close the tab.
        guard let entry = await DockTabData.of(LogSessions.key, context: context).entry(tab.id), let entry
        else { return true }
        return LogTabData(stored: entry) != nil
      },
      install: { docks in
        docks.resources?.actions.logs = { [weak docks] object, container in
          guard let docks else { return }
          Task { await open(object, container: container, docks: docks) }
        }
      })
  }

  /// `createPodLogsTab` and `createWorkloadLogsTab`.
  static func open(
    _ object: ResourceObjectRef, container: String?, docks: DockCenter, sessions: LogSessions = .shared
  ) async {
    let dock = docks.store(for: object.clusterId)
    await dock.load()
    guard let context = dock.context, let client = context.session?.client else { return }
    do {
      let data: LogTabData
      let title: String
      if object.kind == "Pod" {
        let pod = try await client.get(
          Pod.self, resource: Pod.resource, name: object.name, namespace: object.namespace)
        let owner = pod.ownerReferences.first.flatMap { owner in
          owner.uid.map { LogTabData.Owner(uid: $0, name: owner.name, kind: owner.kind) }
        }
        data = LogTabData(
          owner: owner, selectedPodId: pod.id, namespace: pod.namespace ?? "",
          selectedContainer: container ?? LogTabData.defaultContainer(of: pod) ?? "")
        title = "Pod \(pod.name)"
      } else {
        guard let found = try await workload(object, source: sessions.source(context), client: client) else {
          docks.resources?.notifications?.showInfo("\(object.kind) \(object.name) has no pod to read logs from.")
          return
        }
        data = found
        title = "\(object.kind) \(object.name)"
      }
      create(data, title: title, context: context, sessions: sessions)
    } catch {
      docks.resources?.notifications?.showError("Failed to open the logs: \(EditorFailure.describe(error))")
    }
  }

  private static func workload(
    _ object: ResourceObjectRef, source: LogSource, client: KubeClient
  ) async throws -> LogTabData? {
    let raw = try await RawResources { client }.get(object.selfLink)
    guard let uid = raw["metadata"]?["uid"]?.stringValue else { return nil }
    var selector: [String] = []
    if object.kind == "Deployment" {
      // A Deployment owns its pods through its ReplicaSets: its labels select them.
      func labels(_ value: KubeOrderedValue?) -> [String] {
        guard case .object(let members)? = value else { return [] }
        return members.compactMap { member in member.value.stringValue.map { "\(member.key)=\($0)" } }
      }
      selector = labels(raw["spec"]?["selector"]?["matchLabels"])
      if selector.isEmpty { selector = labels(raw["spec"]?["template"]?["metadata"]?["labels"]) }
      // A selector without labels would match every pod of the namespace.
      if selector.isEmpty { return nil }
    }
    let namespace = object.namespace ?? ""
    let pods = try await source.pods(namespace: namespace, labels: selector)
      .filter { pod in !selector.isEmpty || pod.ownerReferences.contains { $0.uid == uid } }
      .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    guard let first = pods.first, let container = LogTabData.defaultContainer(of: first) else { return nil }
    var data = LogTabData(
      owner: .init(uid: uid, name: object.name, kind: object.kind), selectedPodId: first.id, namespace: namespace,
      selectedContainer: container)
    data.combined = true
    data.podSelector = selector
    return data
  }

  private static func create(_ data: LogTabData, title: String, context: DockContext, sessions: LogSessions) {
    var data = data
    // The saved choices, but never "previous", which is about one pod.
    let preferences = LogPreferences.read(context.resources)
    data.showTimestamps = preferences.showTimestamps
    data.showWordWrap = preferences.showWordWrap
    let id = "log-tab-\(UUID().uuidString.lowercased())"
    let session = sessions.make(id, data: data, context: context)
    session.onData(data)
    context.dock.createTab(kind: kind, title: title, id: id, addNumber: false)
  }
}
