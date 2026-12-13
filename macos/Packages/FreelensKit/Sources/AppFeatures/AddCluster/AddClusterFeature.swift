/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation
import Observation
import SidecarClient
import SwiftUI

/// The page that adds clusters from a pasted kubeconfig, and the dialog that shows a kubeconfig,
/// which other features open, such as the kubeconfig of a service account.
@MainActor
@Observable
public final class AddClusterFeature {
  public let shell: ShellModel
  public let kubeconfigDialog: KubeconfigDialogPresenter

  public init(shell: ShellModel) {
    self.shell = shell
    kubeconfigDialog = KubeconfigDialogPresenter(notifications: shell.notifications)
    shell.pageProviders.append(AddClusterPageProvider(feature: self))
    shell.rootComponents.append { [kubeconfigDialog] in
      AnyView(KubeconfigDialogHost(presenter: kubeconfigDialog))
    }
  }
}

/// Shows the add cluster page for its route.
@MainActor
struct AddClusterPageProvider: ShellPageProvider {
  let feature: AddClusterFeature

  func content(for route: ShellRoute, model: ShellModel) -> AnyView? {
    guard case .addCluster = route else { return nil }
    return AnyView(AddClusterView(shell: model))
  }
}

/// The state of the add cluster page, as `NonInjectedAddCluster`.
@MainActor
@Observable
final class AddClusterModel {
  struct Context: Equatable {
    var name: String
    var error: String?
  }

  let shell: ShellModel
  var customConfig = "" {
    didSet {
      guard customConfig != oldValue else { return }
      errors = []
      changeCount += 1
      scheduleRefresh()
    }
  }
  private(set) var contexts: [Context] = []
  private(set) var errors: [String] = []
  private(set) var isWaiting = false
  @ObservationIgnored private var changeCount = 0
  @ObservationIgnored private var refreshTask: Task<Void, Never>?
  @ObservationIgnored let debounce: Duration

  init(shell: ShellModel, debounce: Duration = .milliseconds(500)) {
    self.shell = shell
    self.debounce = debounce
  }

  /// The errors of the paste, then those of its contexts.
  var allErrors: [String] {
    errors + contexts.compactMap(\.error)
  }

  var addLabel: String { contexts.count == 1 ? "Add cluster" : "Add clusters" }

  /// Parses the paste 500 ms after the last change. Only the answer for the paste as it is now
  /// shows: an answer that comes after a change is for a paste since replaced.
  private func scheduleRefresh() {
    refreshTask?.cancel()
    refreshTask = Task { [weak self, debounce] in
      try? await Task.sleep(for: debounce)
      guard !Task.isCancelled else { return }
      await self?.refreshContexts()
    }
  }

  func refreshContexts() async {
    let change = changeCount
    let content = customConfig.trimmingCharacters(in: .whitespacesAndNewlines)
    guard let messaging = shell.messaging else { return }
    let answer: JSONValue
    do {
      answer = try await messaging.request("parse-pasted-kubeconfig", payload: .string(content.isEmpty ? "{}" : content))
    } catch {
      answer = ["contexts": [], "error": .string(String(describing: error))]
    }
    guard change == changeCount else { return }
    // The contexts are a map by name in the Electron page: a name keeps the place of its first
    // context and the error of its last one.
    var parsed: [Context] = []
    for context in answer["contexts"]?.arrayValue ?? [] {
      guard let name = context["name"]?.stringValue else { continue }
      let entry = Context(name: name, error: context["error"]?.stringValue)
      if let index = parsed.firstIndex(where: { $0.name == name }) {
        parsed[index] = entry
      } else {
        parsed.append(entry)
      }
    }
    contexts = parsed
    if let error = answer["error"]?.stringValue {
      errors.append(error)
    }
    if contexts.isEmpty {
      errors.append("No contexts defined, either missing the \"contexts\" field, or it is empty.")
    }
  }

  /// Writes the paste to a kubeconfig of Freelens and goes to the catalog. When main cannot write
  /// it, the page says why and keeps waiting, as the Electron page does.
  func addClusters() async {
    isWaiting = true
    let content = customConfig.trimmingCharacters(in: .whitespacesAndNewlines)
    var failure: String?
    do {
      guard let messaging = shell.messaging else { throw CatalogError.notConnected }
      let result = try await messaging.request("add-pasted-kubeconfig", payload: .string(content))
      if result["callWasSuccessful"] != .bool(true) {
        failure = result["error"]?.stringValue ?? "unknown error"
      }
    } catch {
      failure = String(describing: error)
    }
    if let failure {
      shell.notifications.showError("Failed to add clusters: \(failure)")
      return
    }
    shell.notifications.showSuccess("Successfully added \(contexts.count) new cluster(s)")
    shell.navigator.navigate(to: .catalog())
  }
}
