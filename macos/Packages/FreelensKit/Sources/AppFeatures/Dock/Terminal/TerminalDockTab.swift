/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import DesignSystem
import Foundation
import KubeKit
import SidecarClient
import SwiftUI

/// The terminal tabs of the dock: the shell of a cluster, of a node, of a pod and of a debug container.
/// A drain is also a `terminal` tab; its kind comes before this one.
@MainActor
enum TerminalDockTab {
  static let kind = "terminal"

  static func tabKind(sessions: TerminalSessions = .shared) -> DockTabKind {
    DockTabKind(
      kind: kind, systemImage: "terminal",
      newTab: DockNewTabItem(title: "Terminal session", systemImage: "terminal", orderNumber: 0) { context in
        context.dock.createTab(kind: kind, title: "Terminal")
      },
      content: { tab, context in
        TerminalScreen(clusterId: context.clusterId, tabId: tab.id, stored: tab.extra, center: context.center)
      },
      onClose: { tab, context in sessions.close(clusterId: context.clusterId, tabId: tab.id) },
      onDisconnect: { sessions.disconnect(clusterId: $0) },
      install: { install(in: $0) })
  }

  private static func install(in center: DockCenter) {
    center.shell?.commandPalette.openClusterTerminal = { [weak center] in
      center?.activeStore?.createTab(kind: kind, title: "Terminal")
    }
    center.shell?.pageProviders.append(StandaloneTerminalPageProvider(center: center))
    NodeShellActions.shared.open = { [weak center] clusterId, node in
      center?.store(for: clusterId).createTab(kind: kind, title: "Node: \(node)", extra: ["node": .string(node)])
    }
    center.resources?.actions.shell = { [weak center] object, container in
      center.map { openPod(in: $0, object: object, container: container, attach: false) }
    }
    center.resources?.actions.attach = { [weak center] object, container in
      center.map { openPod(in: $0, object: object, container: container, attach: true) }
    }
    center.resources?.actions.debug = { [weak center] clusterId, spec in
      center?.store(for: clusterId).createTab(
        kind: kind, title: "Debug: \(spec.pod) (namespace: \(spec.namespace))", extra: ["debugContainer": spec.stored])
    }
    PodDebugActions.shared.attach = { [weak center] object, container in
      center.map { attachDebugContainer(in: $0, object: object, container: container) }
    }
    PodDebugActions.shared.stop = { [weak center] object, container in
      try await stopDebugContainer(proxy: center?.shell?.proxy, object: object, container: container)
    }
  }

  // MARK: Pods

  /// The Shell and Attach to Pod items of a pod.
  private static func openPod(in center: DockCenter, object: ResourceObjectRef, container: String?, attach: Bool) {
    guard let namespace = object.namespace else { return }
    func open(windows: Bool) {
      let title = "Pod: \(object.name) (namespace: \(namespace))\(attach ? " [Attached]" : "")"
      center.store(for: object.clusterId).createTab(
        kind: kind, title: title,
        extra: ["podTerminal": podTarget(
          namespace: namespace, pod: object.name, container: container, attach: attach, windows: windows)])
    }
    // The node of the pod decides the shell: PowerShell on Windows. Attach runs no shell.
    guard !attach, let session = center.frame?.session(for: object.clusterId) else {
      return open(windows: false)
    }
    Task {
      var pod = await session.pods.item(name: object.name, namespace: namespace)
      if pod == nil {
        pod = try? await session.client.get(Pod.self, resource: Pod.resource, name: object.name, namespace: namespace)
      }
      open(windows: pod?.selectedNodeOs == "windows")
    }
  }

  static func podTarget(namespace: String, pod: String, container: String?, attach: Bool, windows: Bool) -> JSONValue {
    var target: [String: JSONValue] = [
      "mode": .string(attach ? "attach" : "exec"), "namespace": .string(namespace), "pod": .string(pod),
    ]
    if let container, !container.isEmpty { target["container"] = .string(container) }
    if !attach { target["windows"] = .bool(windows) }
    return .object(target)
  }

  // MARK: Debug containers

  /// The Attach button of a running debug container: a terminal that finds it in the pod and attaches.
  private static func attachDebugContainer(in center: DockCenter, object: ResourceObjectRef, container: String) {
    guard let namespace = object.namespace, let session = center.frame?.session(for: object.clusterId) else { return }
    Task {
      do {
        let data = try await session.client.send(
          KubeRequest(
            path: "\(KubeClient.apiBase)/api/v1/namespaces/\(TerminalQuery.encode(namespace))/pods/\(TerminalQuery.encode(object.name))"))
        let pod = try JSONValue.parse(data)
        center.store(for: object.clusterId).createTab(
          kind: kind, title: "Debug: \(object.name) (namespace: \(namespace))",
          extra: ["debugContainer": debugTarget(pod: pod, namespace: namespace, name: object.name, container: container)])
      } catch {
        center.resources?.notifications?.showError("Failed to attach to \(container): \(NodeDrainer.message(error))")
      }
    }
  }

  static func debugTarget(pod: JSONValue, namespace: String, name: String, container: String) -> JSONValue {
    var ephemeral: JSONValue?
    if case .array(let containers)? = pod["spec"]?["ephemeralContainers"] {
      ephemeral = containers.first { $0["name"]?.stringValue == container }
    }
    var first: String?
    if case .array(let containers)? = pod["spec"]?["containers"] { first = containers.first?["name"]?.stringValue }
    return .object([
      "namespace": .string(namespace), "pod": .string(name),
      "podUid": .string(pod["metadata"]?["uid"]?.stringValue ?? ""), "container": .string(container),
      "image": .string(ephemeral?["image"]?.stringValue ?? ""),
      "target": .string(ephemeral?["targetContainerName"]?.stringValue ?? first ?? ""),
    ])
  }

  /// The Stop button of a running debug container (`POST /debug-containers/stop`): main runs
  /// `kubectl exec` in it.
  private static func stopDebugContainer(proxy: ProxyClient?, object: ResourceObjectRef, container: String) async throws {
    guard let proxy, let namespace = object.namespace else { throw DebugStopError(description: "Not connected.") }
    var request = try proxy.request(path: "/api/debug-containers/stop", method: "POST")
    request.setValue("\(object.clusterId).renderer.freelens.app", forHTTPHeaderField: "Host")
    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
    request.httpBody = try JSONSerialization.data(
      withJSONObject: ["namespace": namespace, "pod": object.name, "container": container])
    let (data, response) = try await proxy.session.data(for: request)
    let status = (response as? HTTPURLResponse)?.statusCode ?? 0
    guard (200..<300).contains(status) else {
      let message = (try? JSONValue.parse(data))?["message"]?.stringValue
      throw DebugStopError(description: message ?? "HTTP \(status)")
    }
  }
}

struct DebugStopError: Error, CustomStringConvertible {
  var description: String
}
