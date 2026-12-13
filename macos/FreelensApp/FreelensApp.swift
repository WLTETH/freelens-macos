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
  @State private var shell = AppShell()

  var body: some Scene {
    WindowGroup("Freelens") {
      AppShellView(model: shell.model)
    }
  }
}

/// The state of the window and its connection to the sidecar. It lives as long as the app, so
/// that closing and reopening the window keeps the connection.
@MainActor
@Observable
final class AppShell {
  let model = ShellModel()
  let cluster: ClusterFeature
  @ObservationIgnored private var connection: Task<Void, Never>?

  init() {
    cluster = ClusterFeature(shell: model)
    model.openURL = { NSWorkspace.shared.open($0) }
    model.pageProviders.append(ClusterSettingsPageProvider(shell: model))
    cluster.install()
    connection = Task { [model, cluster] in
      await Self.followSidecar(model: model, cluster: cluster)
    }
  }

  /// Starts the sidecar, and connects the shell and the cluster frames each time the sidecar is ready.
  private static func followSidecar(model: ShellModel, cluster: ClusterFeature) async {
    guard let launch = SidecarLocation.launchConfiguration() else { return }
    let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    let supervisor = SidecarSupervisor(launch: launch, client: .init(name: "Freelens", version: version))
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
          case .failed(.alreadyRunning):
            await MainActor.run { model.proxy = nil }
            continuation.yield(.disconnected)
            await AlreadyRunningAlert.show()
          case .waitingToRestart, .failed, .stopped:
            await MainActor.run { model.proxy = nil }
            await cluster.disconnect()
            continuation.yield(.disconnected)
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
