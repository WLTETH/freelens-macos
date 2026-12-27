/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import AppFeatures
import AppKit
import DesignSystem
import OSLog
import SidecarClient
import SwiftUI

@main
struct FreelensApp: App {
  @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

  var body: some Scene {
    WindowGroup("Freelens", id: AppShell.windowID) {
      AppShellView(model: delegate.shell.model)
        .themeAccent(delegate.shell.preferences)
        .registersWindowOpener(delegate.shell.windowOpener, windowID: AppShell.windowID)
        .onOpenURL { delegate.shell.navigation.deepLinks.open($0) }
        // A `freelens://` link goes to the window that is open, as in Electron: it never adds a second.
        .handlesExternalEvents(preferring: ["*"], allowing: ["*"])
    }
    .commands {
      ApplicationCommands(model: delegate.shell.applicationMenu)
    }
    Settings {
      PreferencesView(model: delegate.shell.preferences)
        .themeAccent(delegate.shell.preferences)
    }
    FreelensMenuBarExtra(
      model: delegate.shell.trayMenu, opener: delegate.shell.windowOpener, windowID: AppShell.windowID,
      isInserted: Binding(
        get: { delegate.shell.model.showTrayIcon }, set: { delegate.shell.model.showTrayIcon = $0 }))
  }
}

/// Owns the shell for the life of the app, and stops the sidecar before the app quits. Started at
/// login, the app shows no window, as the Electron app does; the Dock icon opens one. Closing the
/// last window quits the app only when the menu bar extra is off, as in Electron.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
  let shell = AppShell()
  /// Set from a hidden start until a window shows: the window the launch closes must not quit the
  /// app. AppKit may ask about the last window after `close()` returns, so it stays set until then.
  private var isStartingHidden = false
  private var windowObserver: (any NSObjectProtocol)?

  func applicationWillFinishLaunching(_ notification: Notification) {
    // The variant of the last run, before the sidecar answers.
    ThemeAppearance.apply(ThemeAppearance.stored())
  }

  func applicationDidFinishLaunching(_ notification: Notification) {
    // The open-application event of the launch is current here; in applicationWillFinishLaunching
    // it is not yet. SwiftUI has ordered the main window in, but not drawn it.
    let event = NSAppleEventManager.shared().currentAppleEvent
    guard StartHidden.applies(launchEvent: event, arguments: CommandLine.arguments) else { return }
    isStartingHidden = true
    windowObserver = NotificationCenter.default.addObserver(
      forName: NSWindow.didBecomeKeyNotification, object: nil, queue: .main
    ) { [weak self] _ in
      MainActor.assumeIsolated {
        guard let self else { return }
        self.isStartingHidden = false
        if let observer = self.windowObserver { NotificationCenter.default.removeObserver(observer) }
        self.windowObserver = nil
      }
    }
    for window in NSApp.windows where window.isVisible {
      window.close()
    }
  }

  func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
    !isStartingHidden && shell.model.quitsWhenLastWindowCloses
  }

  func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
    guard let supervisor = shell.supervisor else { return .terminateNow }
    Task {
      // What the dock tabs still have to write goes through the sidecar, so it goes first.
      await DockWrites.flush(within: .seconds(2))
      // Quit only once the sidecar, with its proxies and port forwards, has exited.
      supervisor.stopBeforeQuit {
        await MainActor.run { NSApp.reply(toApplicationShouldTerminate: true) }
      }
    }
    return .terminateLater
  }
}

/// The state of the window and its connection to the sidecar. It lives as long as the app, so
/// that closing and reopening the window keeps the connection.
@MainActor
@Observable
final class AppShell {
  static let windowID = "main"

  let model = ShellModel()
  let cluster: ClusterFeature
  /// The supervisor of the sidecar, or `nil` when the app bundle has no sidecar.
  @ObservationIgnored let supervisor: SidecarSupervisor?
  let navigation: NavigationFeature
  let preferences: PreferencesModel
  let applicationMenu = ApplicationMenuModel()
  let trayMenu = TrayMenuModel()
  let windowOpener = WindowOpener()
  /// Follows the pages that the sidecar navigates to, such as those of the menu items.
  let sidecarNavigation: SidecarNavigation
  @ObservationIgnored private var connection: Task<Void, Never>?
  @ObservationIgnored private var features: [AnyObject] = []

  init() {
    cluster = ClusterFeature(shell: model)
    preferences = PreferencesModel()
    model.openURL = { NSWorkspace.shared.open($0) }
    model.pageProviders.append(ClusterSettingsPageProvider(shell: model))
    model.pageProviders.append(PreferencesPageProvider(preferences: preferences))
    preferences.onOpenAtLoginChange = { LoginItem.set($0) }
    preferences.onThemeVariantChange = {
      ThemeAppearance.store($0)
      ThemeAppearance.apply($0)
    }
    // The sidecar takes the focus to show its file dialogs in front; take it back when they close.
    preferences.onDialogClosed = { NSApp.activate() }
    cluster.install()
    let catalog = CatalogFeature(shell: model)
    features = [
      catalog, FavoritesFeature(shell: model, userStore: catalog.userStore), WelcomeFeature(shell: model),
      AddClusterFeature(shell: model),
    ]
    let navigation = NavigationFeature(model: model)
    navigation.deepLinks.showWindow = { NSApplication.shared.activate() }
    self.navigation = navigation
    sidecarNavigation = SidecarNavigation(navigator: model.navigator, windowOpener: windowOpener)
    let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    let launch = SidecarLocation.launchConfiguration()
    preferences.bundledHelmPath = launch.map(SidecarLocation.bundledHelmPath(of:)) ?? ""
    supervisor = launch.map {
      SidecarSupervisor(launch: $0, client: .init(name: "Freelens", version: version))
    }
    configureMenus()
    guard let supervisor else { return }
    let menus = SidecarMenus(applicationMenu: applicationMenu, trayMenu: trayMenu, navigation: sidecarNavigation)
    connection = Task { [model, cluster, preferences] in
      await Self.followSidecar(
        supervisor, model: model, cluster: cluster, navigation: navigation, preferences: preferences, menus: menus)
    }
  }

  /// Back, Forward, Reload and the command palette act on the window, and Quit ends the app with
  /// its sidecar; the sidecar has no window to act on.
  private func configureMenus() {
    applicationMenu.useLocalActions(of: model)
    applicationMenu.startHiddenShortcuts()
    applicationMenu.localActions["quit"] = { NSApp.terminate(nil) }
    trayMenu.localActions = ["quit-app": { NSApp.terminate(nil) }]
  }

  /// Starts the sidecar, and connects the shell, the cluster frames, the navigation, the
  /// preferences and the menus each time the sidecar is ready.
  private static func followSidecar(
    _ supervisor: SidecarSupervisor, model: ShellModel, cluster: ClusterFeature, navigation: NavigationFeature,
    preferences: PreferencesModel, menus: SidecarMenus
  ) async {
    let states = await supervisor.states()
    await supervisor.start()
    let (preferenceEvents, preferenceContinuation) = AsyncStream<ShellConnectionEvent>.makeStream()
    let events = AsyncStream<ShellConnectionEvent> { continuation in
      let task = Task {
        for await state in states {
          switch state {
          case .running(let connection):
            await MainActor.run { model.proxy = connection.proxy }
            await cluster.connect(messaging: connection.channel, proxy: connection.proxy)
            continuation.yield(.connected(connection.channel))
            preferenceContinuation.yield(.connected(connection.channel))
            await navigation.connect(to: connection.channel)
            await menus.connect(to: connection.channel)
          case .failed(.alreadyRunning):
            await MainActor.run { model.proxy = nil }
            continuation.yield(.disconnected)
            preferenceContinuation.yield(.disconnected)
            await menus.disconnect()
            await AlreadyRunningAlert.show()
          case .waitingToRestart, .failed, .stopped:
            await MainActor.run { model.proxy = nil }
            await cluster.disconnect()
            continuation.yield(.disconnected)
            preferenceContinuation.yield(.disconnected)
            await navigation.disconnect()
            await menus.disconnect()
          case .idle, .starting: break
          }
        }
        continuation.finish()
        preferenceContinuation.finish()
      }
      continuation.onTermination = { _ in task.cancel() }
    }
    async let shell: Void = model.follow(events)
    async let settings: Void = preferences.follow(preferenceEvents)
    _ = await (shell, settings)
  }
}

/// The menus of the app that follow the sidecar: the application menu and the menu bar extra, and
/// the pages the sidecar navigates to.
@MainActor
struct SidecarMenus {
  let applicationMenu: ApplicationMenuModel
  let trayMenu: TrayMenuModel
  let navigation: SidecarNavigation

  func connect(to messaging: any ShellMessaging) {
    applicationMenu.connect(to: messaging)
    trayMenu.connect(to: messaging)
    navigation.connect(to: messaging)
  }

  func disconnect() {
    applicationMenu.disconnect()
    trayMenu.disconnect()
    navigation.disconnect()
  }
}

/// Says that another Freelens, such as the Electron app, uses the same data, and quits. The
/// app cannot work without its sidecar, as a second Electron Freelens quits for the first.
@MainActor
enum AlreadyRunningAlert {
  static func show() {
    let alert = NSAlert()
    alert.messageText = "Freelens is already running"
    alert.informativeText = "Another Freelens uses the same clusters and settings. Quit it, then open this app again."
    alert.addButton(withTitle: "Quit")
    alert.runModal()
    NSApp.terminate(nil)
  }
}

/// Where the app finds the sidecar.
enum SidecarLocation {
  private static let logger = Logger(subsystem: "app.freelens.macos", category: "sidecar")

  /// The sidecar in the app bundle, or `nil` when the bundle has none. The app then runs without
  /// clusters or extensions, and says so in the log.
  static func launchConfiguration() -> SidecarLaunchConfiguration? {
    let directory = Bundle.main.resourceURL?.appending(path: "sidecar", directoryHint: .isDirectory)
    guard let directory,
      let executable = Bundle(url: directory.appending(path: "Freelens Sidecar.app"))?.executableURL,
      FileManager.default.isExecutableFile(atPath: executable.path(percentEncoded: false))
    else {
      let place = directory?.path(percentEncoded: false) ?? "the app bundle"
      logger.error("No sidecar in \(place, privacy: .public). The app runs without clusters and extensions.")
      return nil
    }
    return SidecarLaunchConfiguration(executableURL: executable)
  }

  /// The helm the sidecar bundles, the default of the helm path in the preferences: the
  /// `Resources/<arch>/helm` of the sidecar app.
  static func bundledHelmPath(of launch: SidecarLaunchConfiguration) -> String {
    #if arch(arm64)
      let architecture = "arm64"
    #else
      let architecture = "x64"
    #endif
    return launch.executableURL.deletingLastPathComponent().deletingLastPathComponent()
      .appending(path: "Resources").appending(path: architecture).appending(path: "helm")
      .path(percentEncoded: false)
  }
}
