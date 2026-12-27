/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import DesignSystem
import Foundation

/// Which binary a cluster runs in place of the one of the global preferences.
public enum ClusterBinary: Sendable {
  case kubectl
  case helm

  public var name: String {
    switch self {
    case .kubectl: "kubectl"
    case .helm: "helm"
    }
  }
}

/// Every change of a setting, with the rules the Electron app applies before it saves: what is
/// trimmed, what an empty value clears, and what is checked first.
@MainActor
public final class ClusterSettingsActions {
  public let store: ClusterSettingsStore
  public let environment: ClusterSettingsEnvironment
  let notifications: NotificationStore

  public init(store: ClusterSettingsStore, environment: ClusterSettingsEnvironment, notifications: NotificationStore) {
    self.store = store
    self.environment = environment
    self.notifications = notifications
  }

  private func change(_ id: String, _ change: (inout ClusterPreferences) -> Void) {
    store.updatePreferences(of: id, change)
  }

  // MARK: General

  /// The name is saved as typed, empty included; the entity then falls back to the context name.
  public func saveName(_ name: String, of id: String) {
    change(id) { $0.clusterName = name }
  }

  /// The label is trimmed. An empty one clears the saved label to `null`, and does nothing when
  /// none is saved.
  public func saveShortName(_ text: String, of id: String) {
    let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
    if !value.isEmpty {
      change(id) { $0.iconShortName = .value(value) }
    } else if let saved = store.model.preferences(of: id)?.iconShortName.text, !saved.isEmpty {
      change(id) { $0.iconShortName = .cleared }
    }
  }

  /// A color, an image as a `data:` URL, or `nil` for the color the name gives.
  public func setIcon(_ icon: String?, of id: String) {
    change(id) { $0.icon = icon.map(StoredText.value) ?? .cleared }
  }

  public func pickIconImage(of id: String) async {
    do {
      if let image = try await environment.pickIcon() { setIcon(image, of: id) }
    } catch {
      notifications.showError(String(describing: error))
    }
  }

  // MARK: Kubernetes

  /// Saves the path of a binary: trimmed, `~` resolved, and an empty path clears it. It returns
  /// the text the field shows afterwards.
  @discardableResult
  public func commitBinaryPath(_ value: String, binary: ClusterBinary, of id: String) -> String {
    let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
    let resolved = trimmed.isEmpty ? "" : SettingRules.resolveTilde(trimmed)
    change(id) {
      switch binary {
      case .kubectl: $0.kubectlPath = resolved.isEmpty ? nil : resolved
      case .helm: $0.helmPath = resolved.isEmpty ? nil : resolved
      }
    }
    return resolved
  }

  /// The error under the path field, or `nil` when the path exists or the field is empty.
  public func binaryPathError(_ path: String) async -> String? {
    guard !path.isEmpty else { return nil }
    let answer = await environment.pathKind(path)
    if let answer, answer.isExisting { return nil }
    return "\"\(path)\" is not a valid file path"
  }

  // MARK: Proxy

  /// The proxy is saved as typed, empty included.
  public func saveProxy(_ value: String, of id: String) {
    change(id) { $0.httpsProxy = value }
  }

  // MARK: Terminal

  public enum DirectoryResult: Equatable, Sendable {
    case cleared
    /// Saved; the field shows this text, with `~` resolved.
    case saved(String)
    /// Main did not say it is a directory. Nothing was saved, and the field keeps what was typed.
    case refused
  }

  /// Saves the working directory. An empty one clears it. Another one is saved only when main
  /// says it is a directory: otherwise nothing is saved and an error shows.
  @discardableResult
  public func commitWorkingDirectory(_ directory: String, of id: String) async -> DirectoryResult {
    guard !directory.isEmpty else {
      change(id) { $0.terminalCWD = nil }
      return .cleared
    }
    let resolved = SettingRules.resolveTilde(directory)
    let answer = await environment.pathKind(resolved)
    if let reason = SettingRules.directoryError(for: answer) {
      notifications.showError("Your changes were not saved because \(reason)", title: "Terminal Working Directory")
      return .refused
    }
    change(id) { $0.terminalCWD = resolved }
    return .saved(resolved)
  }

  public func saveDefaultNamespace(_ value: String, of id: String) {
    change(id) { $0.defaultNamespace = value.isEmpty ? nil : value }
  }

  // MARK: Namespaces

  /// Adds the names of a comma-separated list, each after the ones that are there already.
  /// Text that is not a list of DNS names is not added.
  public func addAccessibleNamespaces(_ text: String, of id: String) {
    guard !text.isEmpty, SettingRules.isSystemNames(text) else { return }
    var namespaces = store.model.accessibleNamespaces(of: id)
    for name in text.split(separator: ",", omittingEmptySubsequences: false).map(String.init)
    where !namespaces.contains(name) {
      namespaces.append(name)
    }
    store.setAccessibleNamespaces(of: id, namespaces)
  }

  public func removeAccessibleNamespace(_ name: String, of id: String) {
    store.setAccessibleNamespaces(of: id, store.model.accessibleNamespaces(of: id).filter { $0 != name })
  }

  public func setSkipNamespaceAuthorizationCheck(_ skip: Bool, of id: String) {
    change(id) { $0.skipNamespaceAuthorizationCheck = skip }
  }

  // MARK: Node shell and debug

  /// Saves the four values of the page. An empty one clears its preference.
  public func saveNodeShell(_ values: NodeShellValues, of id: String) {
    change(id) {
      $0.nodeShellImage = values.nodeShellImage.nilIfEmpty
      $0.nodeShellWindowsImage = values.nodeShellWindowsImage.nilIfEmpty
      $0.imagePullSecret = values.imagePullSecret.nilIfEmpty
      $0.debugContainerImage = values.debugContainerImage.nilIfEmpty
    }
  }

  // MARK: Metrics

  public func saveProvider(_ type: String?, of id: String) {
    change(id) { $0.prometheusProviderType = type }
  }

  public func savePrometheus(_ values: PrometheusFormValues, providerType: String?, of id: String) {
    let address = values.address(isOpenShift: providerType == "openshift")
    change(id) { $0.prometheus = address }
  }

  public func saveRequestMethod(_ method: String, of id: String) {
    change(id) { $0.prometheusRequestMethod = method }
  }

  public func saveFilesystemMountpoints(_ value: String, of id: String) {
    change(id) { $0.filesystemMountpoints = value }
  }

  public func setHiddenMetrics(_ metrics: [String], of id: String) {
    change(id) { $0.hiddenMetrics = metrics }
  }

  /// "Hide all metrics" saves the names of the cases of the enum, as the Electron app does.
  public func hideAllMetrics(of id: String) {
    setHiddenMetrics(ClusterMetricsResourceType.allCases.map(\.enumKey), of: id)
  }

  public func showAllMetrics(of id: String) {
    setHiddenMetrics([], of: id)
  }
}

/// The four fields of the Node Shell and Debug page.
public struct NodeShellValues: Equatable, Sendable {
  public var nodeShellImage: String
  public var nodeShellWindowsImage: String
  public var imagePullSecret: String
  public var debugContainerImage: String

  public init(
    nodeShellImage: String = "", nodeShellWindowsImage: String = "", imagePullSecret: String = "",
    debugContainerImage: String = ""
  ) {
    self.nodeShellImage = nodeShellImage
    self.nodeShellWindowsImage = nodeShellWindowsImage
    self.imagePullSecret = imagePullSecret
    self.debugContainerImage = debugContainerImage
  }

  public init(saved: ClusterPreferences) {
    self.init(
      nodeShellImage: saved.nodeShellImage ?? "", nodeShellWindowsImage: saved.nodeShellWindowsImage ?? "",
      imagePullSecret: saved.imagePullSecret ?? "", debugContainerImage: saved.debugContainerImage ?? "")
  }
}

extension String {
  fileprivate var nilIfEmpty: String? { isEmpty ? nil : self }
}
