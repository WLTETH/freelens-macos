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
  @ObservationIgnored private var connection: Task<Void, Never>?

  init() {
    model.openURL = { NSWorkspace.shared.open($0) }
    model.pageProviders.append(ClusterSettingsPageProvider(shell: model))
    connection = Task { [model] in
      await Self.followSidecar(model: model)
    }
  }

  /// Starts the sidecar, and connects the shell each time the sidecar is ready.
  private static func followSidecar(model: ShellModel) async {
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
            continuation.yield(.connected(connection.channel))
          case .waitingToRestart, .failed, .stopped:
            await MainActor.run { model.proxy = nil }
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
