/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation
import SidecarClient
import os

/// The channels of the sidecar that the links use.
public enum DeepLinkChannels {
  /// Routes a `freelens://extension/…` link to the handlers of the extensions in the sidecar.
  public static let route = "protocol-handler:route"
  /// A link the sidecar could not route: `[error, url]`.
  public static let invalid = "protocol-handler:invalid"
  /// The result of a link to an extension: `[url, attempt]`.
  public static let extensionAttempt = "protocol-handler:extension"
}

/// Runs the `freelens://` links: the pages of the app natively, as the handlers of the Electron
/// renderer do, and the links to extensions in the sidecar, as its main process does.
///
/// Links run one after the other, in the order they arrive.
@MainActor
public final class DeepLinkRouter {
  private let model: ShellModel
  private var messaging: (any ShellMessaging)?
  private var queue: [String] = []
  private var draining = false
  private var extensionLinks: [String] = []
  private var listeners: [Task<Void, Never>] = []

  /// Brings the window to the front. Set by the app.
  public var showWindow: @MainActor () -> Void = {}
  /// Starts the installation of an extension, after the link opened the extensions page. The
  /// extension manager gives it.
  public var installExtension: @MainActor (_ name: String, _ version: String?) -> Void = { _, _ in }
  /// How long a link that needs the catalog waits for it.
  public var catalogTimeout: Duration = .seconds(10)

  private static let logger = Logger(subsystem: "app.freelens", category: "DeepLink")

  public init(model: ShellModel) {
    self.model = model
  }

  /// Runs a link, after it shows the window.
  public func open(_ url: URL) {
    open(url.absoluteString)
  }

  public func open(_ raw: String) {
    showWindow()
    queue.append(raw)
    guard !draining else { return }
    draining = true
    Task {
      while !queue.isEmpty {
        await route(queue.removeFirst())
      }
      draining = false
    }
  }

  // MARK: Sidecar

  /// Follows the messages of the sidecar about links, and sends the links to extensions that wait.
  public func connect(to messaging: any ShellMessaging) async {
    disconnect()
    self.messaging = messaging
    do {
      let invalid = try await messaging.messages(on: DeepLinkChannels.invalid)
      let attempts = try await messaging.messages(on: DeepLinkChannels.extensionAttempt)
      listeners = [
        Task { [weak self] in
          // The stream fails when the connection closes, which `disconnect` handles.
          do { for try await payload in invalid { self?.showInvalid(payload) } } catch {}
        },
        Task { [weak self] in
          do { for try await payload in attempts { self?.showAttempt(payload) } } catch {}
        },
      ]
    } catch {
      Self.logger.error("Cannot follow the links of the sidecar: \(String(describing: error), privacy: .public)")
    }
    let waiting = extensionLinks
    extensionLinks = []
    for link in waiting { await forward(link) }
  }

  public func disconnect() {
    listeners.forEach { $0.cancel() }
    listeners = []
    messaging = nil
  }

  private func forward(_ raw: String) async {
    guard let messaging else {
      extensionLinks.append(raw)
      return
    }
    do {
      _ = try await messaging.request(DeepLinkChannels.route, payload: .string(raw))
    } catch {
      showFailure(raw, error: String(describing: error))
    }
  }

  /// `[error, url]`, as the main process of Electron broadcasts a link it cannot route.
  private func showInvalid(_ payload: JSONValue) {
    guard case .array(let values) = payload, values.count >= 2, let error = values[0].stringValue,
      let url = values[1].stringValue
    else { return }
    showFailure(url, error: error)
  }

  /// `[url, attempt]`. The renderer of Electron says so when no handler answered.
  private func showAttempt(_ payload: JSONValue) {
    guard case .array(let values) = payload, values.count >= 2, let url = values[0].stringValue,
      let attempt = values[1].stringValue
    else { return }
    switch attempt {
    case "missing":
      model.notifications.showShortInfo(
        Self.text("Unknown action ", code: url, ". Are you on the latest version of the extension?"))
    case "no-extension":
      model.notifications.showShortInfo(
        Self.text(
          "Missing extension for action ", code: url,
          ". Not able to find extension in our known list. Try installing it manually."))
    default: break
    }
  }

  // MARK: Routes

  private func route(_ raw: String) async {
    let link = DeepLink(raw)
    let navigator = model.navigator
    switch link {
    case .preferences(let highlight):
      // The handler of Electron does nothing without a tab.
      if let tab = highlight, !tab.isEmpty { navigator.navigate(to: .preferences(tab: tab)) }
    case .root(let tail):
      if let tail, !tail.isEmpty {
        model.notifications.showShortInfo(
          Self.text("Unknown Action for ", code: "freelens://app/\(tail)", ". Are you on the latest version?"))
      }
      navigator.navigate(to: .catalog())
    case .catalog(let group, let kind):
      navigator.navigate(to: .catalog(group: group, kind: kind))
    case .addCluster:
      navigator.navigate(to: .addCluster)
    case .entitySettings(let id):
      await waitForCatalog()
      if model.entities[id] != nil {
        navigator.navigate(to: .entitySettings(entityId: id))
      } else {
        showUnknownEntity(id)
      }
    case .cluster(let id):
      await waitForCatalog()
      if isCluster(id) { navigator.navigate(to: .cluster(id: id)) } else { showUnknownEntity(id) }
    case .clusterSettings(let id):
      await waitForCatalog()
      if isCluster(id) { navigator.navigate(to: .entitySettings(entityId: id)) } else { showUnknownEntity(id) }
    case .extensions(let tab):
      navigator.navigate(to: .extensions(tab: tab))
    case .installExtension(let name, let version):
      navigator.navigate(to: .extensions())
      installExtension(name, version)
    case .extensionRoute(let url):
      await forward(url)
    case .invalid(let error):
      showFailure(raw, error: error)
    }
  }

  private func isCluster(_ id: String) -> Bool {
    model.entities[id]?.kind == "KubernetesCluster"
  }

  private func showUnknownEntity(_ id: String) {
    model.notifications.showShortInfo(Self.text("Unknown catalog entity ", code: id, "."))
  }

  private func showFailure(_ url: String, error: String) {
    var message = AttributedString("Failed to route ")
    message.append(Self.code(url))
    message.append(AttributedString(".\nError: \(error)"))
    model.notifications.showError(message)
  }

  /// The catalog has the built-in entities as soon as it loads, so an empty one has not loaded.
  private func waitForCatalog() async {
    let deadline = ContinuousClock.now + catalogTimeout
    while model.entities.isEmpty, ContinuousClock.now < deadline {
      try? await Task.sleep(for: .milliseconds(50))
    }
  }

  private static func code(_ text: String) -> AttributedString {
    var code = AttributedString(text)
    code.inlinePresentationIntent = .code
    return code
  }

  private static func text(_ before: String, code text: String, _ after: String) -> AttributedString {
    var result = AttributedString(before)
    result.append(code(text))
    result.append(AttributedString(after))
    return result
  }
}
