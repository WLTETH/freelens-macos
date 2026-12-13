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
    WindowGroup("Freelens") {
      AppShellView(model: delegate.shell.model)
        .onOpenURL { delegate.shell.navigation.deepLinks.open($0) }
        // A `freelens://` link goes to the window that is open, as in Electron: it never adds a second.
        .handlesExternalEvents(preferring: ["*"], allowing: ["*"])
    }
  }
}

/// Owns the shell for the life of the app, and stops the sidecar before the app quits.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
  let shell = AppShell()

  func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
    guard let supervisor = shell.supervisor else { return .terminateNow }
    // Quit only once the sidecar, with its proxies and port forwards, has exited.
    supervisor.stopBeforeQuit {
      await MainActor.run { NSApp.reply(toApplicationShouldTerminate: true) }
    }
    return .terminateLater
  }
}

/// The state of the window and its connection to the sidecar. It lives as long as the app, so
/// that closing and reopening the window keeps the connection.
@MainActor
@Observable
final class AppShell {
  let model = ShellModel()
  let cluster: ClusterFeature
  /// The supervisor of the sidecar, or `nil` when the app bundle has no sidecar.
  @ObservationIgnored let supervisor: SidecarSupervisor?
  let navigation: NavigationFeature
  @ObservationIgnored private var connection: Task<Void, Never>?
  @ObservationIgnored private var features: [AnyObject] = []

  init() {
    cluster = ClusterFeature(shell: model)
    model.openURL = { NSWorkspace.shared.open($0) }
    model.pageProviders.append(ClusterSettingsPageProvider(shell: model))
    cluster.install()
    let catalog = CatalogFeature(shell: model)
    features = [
      catalog, FavoritesFeature(shell: model, userStore: catalog.userStore), WelcomeFeature(shell: model),
      AddClusterFeature(shell: model),
    ]
    let navigation = NavigationFeature(model: model)
    navigation.deepLinks.showWindow = { NSApplication.shared.activate() }
    self.navigation = navigation
    let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    supervisor = SidecarLocation.launchConfiguration().map {
      SidecarSupervisor(launch: $0, client: .init(name: "Freelens", version: version))
    }
    guard let supervisor else { return }
    connection = Task { [model, cluster] in
      await Self.followSidecar(supervisor, model: model, cluster: cluster, navigation: navigation)
    }
  }

  /// Starts the sidecar, and connects the shell, the cluster frames and the navigation each time the sidecar is ready.
  private static func followSidecar(
    _ supervisor: SidecarSupervisor, model: ShellModel, cluster: ClusterFeature, navigation: NavigationFeature
  ) async {
    let states = await supervisor.states()
    await supervisor.start()
    let events = AsyncStream<ShellConnectionEvent> { continuation in
      let task = Task {
        for await state in states {
          switch state {
          case .running(let connection):
            await MainActor.run { model.proxy = connection.proxy }
            await cluster.connect(messaging: connection.channel, proxy: connection.proxy)
            continuation.yield(.connected(connection.channel))
            await navigation.connect(to: connection.channel)
          case .failed(.alreadyRunning):
            await MainActor.run { model.proxy = nil }
            continuation.yield(.disconnected)
            await AlreadyRunningAlert.show()
          case .waitingToRestart, .failed, .stopped:
            await MainActor.run { model.proxy = nil }
            await cluster.disconnect()
            continuation.yield(.disconnected)
            await navigation.disconnect()
          case .idle, .starting: break
          }
        }
        continuation.finish()
      }
      continuation.onTermination = { _ in task.cancel() }
    }
    await model.follow(events)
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
}
