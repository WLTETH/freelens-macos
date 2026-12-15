/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import DesignSystem
import Foundation
import Observation
import SidecarClient
import SwiftUI
import os

/// The state of the Preferences window. The preferences live in `lens-user-store` of main, as in
/// the Electron app: the model keeps a copy of the store, and sends the whole store back to main
/// on each change, as a frame of the Electron app does. Main applies it, writes the file, and
/// sends its state back to every frame.
@MainActor
@Observable
public final class PreferencesModel {
  public enum LoadState: Equatable {
    case connecting
    case loaded
    case failed(String)
  }

  public private(set) var preferences: UserPreferences
  public private(set) var loadState: LoadState = .connecting
  public var selectedTab: PreferenceTabID = .app
  public private(set) var themes = ThemeCatalog()
  /// `userData` of main, for the default directories of the binaries.
  public private(set) var userDataDirectory: String?
  /// The path of the helm that the sidecar bundles, the default of the helm path.
  public var bundledHelmPath = ""

  /// The tabs that extensions add under Extensions, after Marketplace.
  public var extensionTabs: [ExtensionPreferenceTab] = []
  /// The content of a tab of an extension, or `nil` while the extension shows none.
  @ObservationIgnored public var extensionTabContent: @MainActor (ExtensionPreferenceTab) -> AnyView? = { _ in nil }

  /// Called with `openAtLogin` each time the preferences load and each time it changes. The native
  /// app registers itself as a login item there: the headless sidecar leaves it to the app.
  @ObservationIgnored public var onOpenAtLoginChange: (@MainActor (Bool) -> Void)?

  /// Called with the variant the app shows each time the preferences load and each time it
  /// changes: the chosen one, or the only variant of a theme that has one. The native app sets the
  /// appearance of its windows there.
  @ObservationIgnored public var onThemeVariantChange: (@MainActor (ThemeVariant) -> Void)?
  @ObservationIgnored private var publishedVariant: ThemeVariant?

  /// Called when a request that can show a file dialog of main returns. The dialog takes the
  /// focus from the app, so the native app takes it back there.
  @ObservationIgnored public var onDialogClosed: (@MainActor () -> Void)?

  public let notifications: NotificationStore
  public let confirm: ConfirmPresenter
  public let defaults: PreferenceDefaults
  let helm: HelmRepositoriesModel
  let kubeconfigSyncs: KubeconfigSyncsModel

  private static let logger = Logger(subsystem: "app.freelens", category: "Preferences")

  @ObservationIgnored private(set) var messaging: (any ShellMessaging)?
  @ObservationIgnored private var sync: CoreStoreSync?
  @ObservationIgnored private var themesTask: Task<Void, Never>?
  @ObservationIgnored private(set) var store: JSONValue = .object([:])
  @ObservationIgnored private var lastSend: Task<Void, Never>?
  /// The stores the app sent that main has not sent back yet, oldest first.
  @ObservationIgnored private var unanswered: [JSONValue] = []

  public init(defaults: PreferenceDefaults = .system, notifications: NotificationStore = NotificationStore()) {
    self.defaults = defaults
    self.notifications = notifications
    confirm = ConfirmPresenter(notifications: notifications)
    preferences = UserPreferences(stored: [:], defaults: defaults)
    helm = HelmRepositoriesModel(notifications: notifications)
    kubeconfigSyncs = KubeconfigSyncsModel()
    kubeconfigSyncs.preferences = self
  }

  // MARK: Connection

  /// The variant the app shows: the only variant of a theme that has one, as `getEffectiveVariant`
  /// picks it, otherwise the choice.
  public var effectiveThemeVariant: ThemeVariant {
    let variants = themes.theme(named: preferences.theme).variants.map(\.variant)
    if variants.count == 1, let only = ThemeVariant(rawValue: variants[0].rawValue) { return only }
    return preferences.themeVariant
  }

  private func publishThemeVariant() {
    let variant = effectiveThemeVariant
    guard variant != publishedVariant else { return }
    publishedVariant = variant
    onThemeVariantChange?(variant)
  }

  /// Loads the preferences and the themes from main, and follows their changes.
  public func connect(to messaging: any ShellMessaging) async {
    disconnect()
    self.messaging = messaging
    helm.messaging = messaging
    loadState = .connecting

    themesTask = Task { [weak self] in
      do {
        let updates = try await messaging.messages(on: PreferencesChannels.importedThemesUpdate)
        let initial = try await messaging.request(PreferencesChannels.initialImportedThemes, payload: .null)
        self?.themes = ThemeCatalog(importedState: initial)
        self?.publishThemeVariant()
        for try await state in updates {
          self?.themes = ThemeCatalog(importedState: state)
          self?.publishThemeVariant()
        }
      } catch {
        Self.logger.error("The themes stopped: \(String(describing: error), privacy: .public)")
      }
    }

    Task { [weak self] in
      guard let answer = try? await messaging.request(PreferencesChannels.appPaths, payload: .null) else { return }
      self?.userDataDirectory = answer["userData"]?.stringValue
    }

    let sync = CoreStoreSync(configName: PreferencesChannels.userStore, messaging: messaging) { [weak self] store in
      self?.apply(store: store)
    }
    self.sync = sync
    do {
      try await sync.start()
    } catch {
      Self.logger.error("Could not load the preferences: \(String(describing: error), privacy: .public)")
      loadState = .failed(String(describing: error))
    }
  }

  /// Connects each time the sidecar is ready and disconnects each time it goes away, until the
  /// events end.
  public func follow(_ events: AsyncStream<ShellConnectionEvent>) async {
    for await event in events {
      switch event {
      case .connected(let messaging): await connect(to: messaging)
      case .disconnected: disconnect()
      }
    }
  }

  public func disconnect() {
    themesTask?.cancel()
    themesTask = nil
    messaging = nil
    helm.messaging = nil
    loadState = .connecting
    unanswered.removeAll()
    if let sync {
      self.sync = nil
      Task { await sync.stop() }
    }
  }

  /// Takes the state of the store that main sent.
  ///
  /// Main sends back each store the app sends. While a later one is on its way, the answer to an
  /// earlier one is skipped, so that a quick series of changes does not flicker back, and a change
  /// made meanwhile does not start from an older store. A store the app did not send is a change
  /// of main or of another window, and replaces what the app has.
  func apply(store: JSONValue) {
    if let index = unanswered.firstIndex(of: store) {
      unanswered.removeFirst(index + 1)
      if !unanswered.isEmpty { return }
    } else {
      unanswered.removeAll()
    }
    self.store = store
    let previous = preferences
    preferences = UserPreferences(stored: Self.preferencesObject(of: store), defaults: defaults)
    let wasLoaded = loadState == .loaded
    loadState = .loaded
    if !wasLoaded || previous.openAtLogin != preferences.openAtLogin {
      onOpenAtLoginChange?(preferences.openAtLogin)
    }
    publishThemeVariant()
  }

  static func preferencesObject(of store: JSONValue) -> [String: JSONValue] {
    if case .object(let members)? = store["preferences"] { return members }
    return [:]
  }

  // MARK: Changes

  /// Changes a preference, shows it at once, and sends the store to main.
  public func change(_ change: PreferenceChange) {
    guard loadState == .loaded, let sync else { return }
    var object = Self.preferencesObject(of: store)
    change.apply(to: &object, defaults: defaults)
    var members: [String: JSONValue] = [:]
    if case .object(let current) = store { members = current }
    members["preferences"] = .object(object)
    let newStore = JSONValue.object(members)
    guard newStore != store else { return }
    let previousOpenAtLogin = preferences.openAtLogin
    store = newStore
    unanswered.append(newStore)
    preferences = UserPreferences(stored: object, defaults: defaults)
    if previousOpenAtLogin != preferences.openAtLogin {
      onOpenAtLoginChange?(preferences.openAtLogin)
    }
    publishThemeVariant()

    // One send after the other, so that main gets the changes in their order.
    let previous = lastSend
    lastSend = Task {
      await previous?.value
      do {
        try await sync.send(newStore)
      } catch {
        Self.logger.error("Could not send the preferences: \(String(describing: error), privacy: .public)")
      }
    }
  }

  /// Waits until the changes so far are sent.
  func flush() async {
    await lastSend?.value
  }

  // MARK: Requests

  /// Asks main which shell a terminal starts for `setting`, or `nil` when main does not answer.
  func lookUpShell(_ setting: String) async -> TerminalShellLookup? {
    guard let messaging,
      let answer = try? await messaging.request(PreferencesChannels.lookUpTerminalShell, payload: .string(setting)),
      let shell = answer["shell"]?.stringValue
    else { return nil }
    return TerminalShellLookup(shell: shell, path: answer["path"]?.stringValue)
  }

  // MARK: Themes

  /// Imports a theme from a file main asks for, or from a URL.
  func importTheme(_ request: JSONValue) async throws -> ThemeImportResponse {
    guard let messaging else { throw PreferencesError.notConnected }
    return ThemeImportResponse(try await requestWithDialog(PreferencesChannels.importTheme, payload: request, on: messaging))
  }

  /// Sends a request whose handler in main can show a file dialog, and gives the focus back to the
  /// app when it returns, however it returns.
  private func requestWithDialog(
    _ channel: String, payload: JSONValue, on messaging: any ShellMessaging
  ) async throws -> JSONValue {
    defer { onDialogClosed?() }
    return try await messaging.request(channel, payload: payload)
  }

  /// Exports a theme to a file main asks for, and says how it went.
  func exportTheme(_ name: String) async {
    do {
      guard let messaging else { throw PreferencesError.notConnected }
      let answer = try await requestWithDialog(PreferencesChannels.exportTheme, payload: .string(name), on: messaging)
      switch answer["status"]?.stringValue {
      case "exported":
        notifications.showSuccess("Exported the theme to \(answer["filePath"]?.stringValue ?? "")")
      case "invalid":
        notifications.showError("Failed to export the theme: \(answer["error"]?.stringValue ?? "")")
      default: break
      }
    } catch {
      notifications.showError("Failed to export the theme: \(Self.describe(error))")
    }
  }

  /// Asks to remove an imported theme. When it is removed, a preference that names it goes back
  /// to the default.
  func removeTheme(_ theme: AvailableTheme) {
    var message = AttributedString("Remove the theme ")
    var name = AttributedString(theme.displayName)
    name.inlinePresentationIntent = .stronglyEmphasized
    message += name
    message += AttributedString("? Its file is deleted from the themes directory.")
    confirm.open(
      ConfirmRequest(message: message, labelOk: "Remove", okRole: .destructive) { [weak self] in
        guard let self else { return }
        do {
          guard let messaging else { throw PreferencesError.notConnected }
          let answer = try await messaging.request(PreferencesChannels.removeTheme, payload: .string(theme.name))
          if answer["status"] == "invalid" {
            notifications.showError("Failed to remove the theme: \(answer["error"]?.stringValue ?? "")")
            return
          }
        } catch {
          notifications.showError("Failed to remove the theme: \(Self.describe(error))")
          return
        }
        if preferences.theme == theme.name {
          change(.theme(PreferenceDefaults.theme))
        }
        if preferences.terminalTheme == theme.name {
          change(.terminalTheme("", preferences.terminalThemeVariant))
        }
      })
  }

  static func describe(_ error: any Error) -> String {
    if let error = error as? ProtocolError { return error.message }
    return String(describing: error)
  }
}

/// The ID of a tab of the preferences: its `pathId` in `/preferences/<pathId>`.
public struct PreferenceTabID: Hashable, Sendable, RawRepresentable {
  public var rawValue: String
  public init(rawValue: String) { self.rawValue = rawValue }

  public static let app = PreferenceTabID(rawValue: "app")
  public static let personalization = PreferenceTabID(rawValue: "personalization")
  public static let proxy = PreferenceTabID(rawValue: "proxy")
  public static let kubernetes = PreferenceTabID(rawValue: "kubernetes")
  public static let editor = PreferenceTabID(rawValue: "editor")
  public static let terminal = PreferenceTabID(rawValue: "terminal")
  public static let marketplace = PreferenceTabID(rawValue: "marketplace")

  /// The tabs of the Preferences group, in their order.
  public static let general: [(id: PreferenceTabID, label: String)] = [
    (.app, "App"), (.personalization, "Personalization"), (.proxy, "Proxy"), (.kubernetes, "Kubernetes"),
    (.editor, "Editor"), (.terminal, "Terminal"),
  ]
}

/// A tab that an extension adds to the preferences.
public struct ExtensionPreferenceTab: Hashable, Sendable, Identifiable {
  /// The `pathId` of the tab in the route.
  public var id: PreferenceTabID
  public var label: String
  public var orderNumber: Int

  public init(id: PreferenceTabID, label: String, orderNumber: Int = 0) {
    self.id = id
    self.label = label
    self.orderNumber = orderNumber
  }
}

/// The shell a terminal starts for a setting (`TerminalShellLookup`).
struct TerminalShellLookup: Equatable {
  var shell: String
  var path: String?
}

enum PreferencesError: Error, CustomStringConvertible {
  case notConnected

  var description: String { "Freelens is not connected to its background process" }
}

/// The answer to an import of a theme (`ImportThemeResponse`).
enum ThemeImportResponse: Equatable {
  case canceled
  case invalid(source: String, error: String)
  case conflict(importId: String, displayName: String, conflicts: [String])
  case expired
  case imported(displayName: String, unknownTokens: [String])

  init(_ answer: JSONValue) {
    func string(_ key: String) -> String { answer[key]?.stringValue ?? "" }
    switch answer["status"]?.stringValue {
    case "invalid": self = .invalid(source: string("source"), error: string("error"))
    case "conflict":
      var conflicts: [String] = []
      if case .array(let items)? = answer["conflicts"] {
        conflicts = items.map(Self.describe(conflict:))
      }
      self = .conflict(importId: string("importId"), displayName: string("displayName"), conflicts: conflicts)
    case "expired": self = .expired
    case "imported":
      var tokens: [String] = []
      if case .array(let items)? = answer["unknownTokens"] { tokens = items.compactMap(\.stringValue) }
      self = .imported(displayName: string("displayName"), unknownTokens: tokens)
    default: self = .canceled
    }
  }

  /// A file the import replaces, as `ImportConflictDescription` names it.
  static func describe(conflict: JSONValue) -> String {
    let fileName = conflict["fileName"]?.stringValue ?? ""
    let displayName = conflict["displayName"]?.stringValue ?? ""
    switch conflict["kind"]?.stringValue {
    case "same-name": return "the imported theme of the same name, \(displayName), in \(fileName)"
    case "other-theme":
      return "\(fileName), which holds another theme, \(displayName) (\(conflict["name"]?.stringValue ?? ""))"
    default: return "\(fileName), which is not a valid theme: \(conflict["error"]?.stringValue ?? "")"
    }
  }
}

extension PreferencesModel {
  /// A binding that shows a preference and changes it.
  func binding<Value>(
    _ keyPath: KeyPath<UserPreferences, Value>, _ makeChange: @escaping (Value) -> PreferenceChange
  ) -> Binding<Value> {
    Binding(get: { self.preferences[keyPath: keyPath] }, set: { self.change(makeChange($0)) })
  }
}

extension PreferencesModel {
  /// Whether something is at `path`, as main finds it, or `nil` when main does not answer.
  func pathExists(_ path: String) async -> Bool? {
    guard let messaging,
      let answer = try? await messaging.request(PreferencesChannels.pathKind, payload: .string(path))
    else { return nil }
    guard let kind = answer["kind"]?.stringValue else { return false }
    return kind != "missing"
  }

  /// The directory kubectl and other binaries download into by default.
  var defaultBinariesDirectory: String {
    userDataDirectory.map { ($0 as NSString).appendingPathComponent("binaries") } ?? ""
  }

  /// The directory of the downloaded kubectl binaries, the default of the kubectl path.
  var defaultKubectlDirectory: String {
    userDataDirectory.map { (($0 as NSString).appendingPathComponent("binaries") as NSString).appendingPathComponent("kubectl") } ?? ""
  }
}

/// What the import dialog does after an import request: close, or stay open with an error.
enum ThemeImportOutcome: Equatable {
  case close
  case stay(error: String?)
}

extension PreferencesModel {
  /// Carries out an import request, as `themes.tsx` does. An error that keeps the theme out is
  /// left to the import dialog, which stays open so that the URL can be corrected; the dialog
  /// closes once the theme is imported, or a question about it is asked.
  func runThemeImport(_ request: JSONValue) async -> ThemeImportOutcome {
    do {
      switch try await importTheme(request) {
      case .canceled:
        return .stay(error: nil)
      case .invalid(let source, let error):
        return .stay(error: "The theme cannot be imported from \(source)\n\(error)")
      case .conflict(let importId, let displayName, let conflicts):
        let message =
          "Importing \(displayName) replaces:\n" + conflicts.map { "• \($0)" }.joined(separator: "\n") + "\nReplace?"
        confirm.open(
          ConfirmRequest(
            message: message, labelOk: "Replace",
            ok: { [weak self] in
              guard let self else { return }
              if case .stay(let error?) = await runThemeImport(["action": "replace", "importId": .string(importId)]) {
                notifications.showError(error)
              }
            },
            cancel: { [weak self] in
              _ = try? await self?.importTheme(["action": "cancel", "importId": .string(importId)])
            }))
        return .close
      case .expired:
        notifications.showError("The import is no longer pending: import the theme again")
        return .close
      case .imported(let displayName, let unknownTokens):
        var message = "Imported the theme \(displayName)."
        if !unknownTokens.isEmpty {
          message += "\nIgnored the tokens this version does not know: \(unknownTokens.joined(separator: ", "))"
        }
        notifications.showSuccess(message)
        return .close
      }
    } catch {
      return .stay(error: "Failed to import the theme: \(Self.describe(error))")
    }
  }
}
