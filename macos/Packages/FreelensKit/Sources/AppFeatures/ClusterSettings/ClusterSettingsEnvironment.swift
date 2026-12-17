/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import AppKit
import Foundation
import KubeKit
import SidecarClient
import UniformTypeIdentifiers

/// A Prometheus provider that main knows (`MetricProviderInfo`).
public struct MetricsProvider: Equatable, Hashable, Sendable, Identifiable {
  public var id: String
  public var name: String
  public var isConfigurable: Bool

  public init(id: String, name: String, isConfigurable: Bool) {
    self.id = id
    self.name = name
    self.isConfigurable = isConfigurable
  }
}

/// What the picker of a path shows.
public struct PathPickRequest: Sendable, Equatable {
  public var message: String
  public var choosesDirectory: Bool

  public init(message: String, choosesDirectory: Bool) {
    self.message = message
    self.choosesDirectory = choosesDirectory
  }
}

/// What the settings need from outside the store: questions to main and the proxy, and the
/// pickers and links of the system. Tests replace each one.
public struct ClusterSettingsEnvironment: Sendable {
  /// What is at a path on the machine of main (`path-kind`). `nil` when main does not answer.
  public var pathKind: @Sendable (String) async -> PathKindAnswer?
  /// The namespace the kubeconfig gives the context of a cluster, for the placeholder of the
  /// default namespace (`cluster-kubeconfig-contexts`). `nil` when there is none.
  public var contextNamespace: @Sendable (_ clusterId: String, _ contextName: String) async -> String?
  /// The providers of the metrics of a cluster (`/api/metrics/providers`).
  public var metricsProviders: @Sendable (_ clusterId: String) async throws -> [MetricsProvider]
  public var pickPath: @MainActor @Sendable (PathPickRequest) async -> String?
  /// The image the user picks for the icon, as a `data:` URL.
  public var pickIcon: @MainActor @Sendable () async throws -> String?
  public var revealInFinder: @MainActor @Sendable (String) -> Void
  public var openLink: @MainActor @Sendable (URL) -> Void

  public init(
    pathKind: @escaping @Sendable (String) async -> PathKindAnswer?,
    contextNamespace: @escaping @Sendable (String, String) async -> String?,
    metricsProviders: @escaping @Sendable (String) async throws -> [MetricsProvider],
    pickPath: @escaping @MainActor @Sendable (PathPickRequest) async -> String?,
    pickIcon: @escaping @MainActor @Sendable () async throws -> String?,
    revealInFinder: @escaping @MainActor @Sendable (String) -> Void,
    openLink: @escaping @MainActor @Sendable (URL) -> Void
  ) {
    self.pathKind = pathKind
    self.contextNamespace = contextNamespace
    self.metricsProviders = metricsProviders
    self.pickPath = pickPath
    self.pickIcon = pickIcon
    self.revealInFinder = revealInFinder
    self.openLink = openLink
  }
}

extension ClusterSettingsEnvironment {
  /// The environment of the running app: questions go to the sidecar of `shell`, and the pickers
  /// are the system panels.
  @MainActor
  public static func live(shell: ShellModel) -> ClusterSettingsEnvironment {
    ClusterSettingsEnvironment(
      pathKind: { [weak shell] path in
        guard let messaging = await shell?.messaging,
          let answer = try? await messaging.request("path-kind", payload: .string(path))
        else { return nil }
        return PathKindAnswer(json: answer)
      },
      contextNamespace: { [weak shell] clusterId, contextName in
        guard let messaging = await shell?.messaging,
          let answer = try? await messaging.request("cluster-kubeconfig-contexts", payload: .string(clusterId)),
          case .array(let contexts)? = answer["contexts"]
        else { return nil }
        let context = contexts.first { $0["name"]?.stringValue == contextName }
        return context?["namespace"]?.stringValue
      },
      metricsProviders: { [weak shell] clusterId in
        guard let proxy = await shell?.proxy else { throw SettingsUnavailable.noProxy }
        let transport = ProxyKubeTransport(proxy: proxy, clusterId: clusterId)
        let response = try await transport.send(KubeRequest(path: "/api/metrics/providers"))
        guard (200..<300).contains(response.status), case .array(let items) = try JSONValue.parse(response.body)
        else { throw SettingsUnavailable.badAnswer(status: response.status) }
        return items.compactMap { item in
          guard let id = item["id"]?.stringValue, let name = item["name"]?.stringValue else { return nil }
          return MetricsProvider(id: id, name: name, isConfigurable: item["isConfigurable"] == .bool(true))
        }
      },
      pickPath: { request in
        let panel = NSOpenPanel()
        panel.message = request.message
        panel.prompt = "Pick"
        panel.canChooseFiles = !request.choosesDirectory
        panel.canChooseDirectories = request.choosesDirectory
        panel.allowsMultipleSelection = false
        panel.showsHiddenFiles = true
        guard await panel.show() == .OK else { return nil }
        return panel.url?.path(percentEncoded: false)
      },
      pickIcon: {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = false
        guard await panel.show() == .OK, let url = panel.url else { return nil }
        return try IconFile.dataURL(of: url)
      },
      revealInFinder: { path in
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
      },
      openLink: { [weak shell] url in shell?.openURL(url) })
  }
}

enum SettingsUnavailable: Error, CustomStringConvertible {
  case noProxy
  case badAnswer(status: Int)

  var description: String {
    switch self {
    case .noProxy: "The proxy is not running"
    case .badAnswer(let status): "The metrics providers answered with status \(status)"
    }
  }
}

/// `readIconFile`: an image file as a `data:` URL.
enum IconFile {
  static func dataURL(of url: URL) throws -> String {
    let data = try Data(contentsOf: url)
    let type = UTType(filenameExtension: url.pathExtension)?.preferredMIMEType ?? "application/octet-stream"
    return "data:\(type);base64,\(data.base64EncodedString())"
  }
}

extension NSOpenPanel {
  @MainActor
  func show() async -> NSApplication.ModalResponse {
    await withCheckedContinuation { continuation in
      begin { continuation.resume(returning: $0) }
    }
  }
}
