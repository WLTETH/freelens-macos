/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import AppFeatures
import AppKit
import DesignSystem
import SidecarClient
import SwiftUI

@main
struct FreelensApp: App {
  @State private var shell = AppShell()

  var body: some Scene {
    WindowGroup("Freelens") {
      AppShellView(model: shell.model)
        .task { await shell.start() }
    }
  }
}

/// The state of the window and its connection to the sidecar.
@MainActor
@Observable
final class AppShell {
  let model = ShellModel()
  @ObservationIgnored private var supervisor: SidecarSupervisor?
  @ObservationIgnored private var started = false

  init() {
    model.openURL = { NSWorkspace.shared.open($0) }
  }

  /// Starts the sidecar, and connects the shell each time the sidecar is ready.
  func start() async {
    guard !started, let launch = SidecarLocation.launchConfiguration() else { return }
    started = true
    let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    let supervisor = SidecarSupervisor(launch: launch, client: .init(name: "Freelens", version: version))
    self.supervisor = supervisor
    let states = await supervisor.states()
    await supervisor.start()
    for await state in states {
      switch state {
      case .running(let connection):
        await model.connect(to: connection.channel)
      case .waitingToRestart, .failed, .stopped:
        model.disconnect()
      case .idle, .starting:
        break
      }
    }
  }
}

/// Where the app finds the sidecar.
enum SidecarLocation {
  /// The sidecar in the app bundle, or `nil` when the bundle has none.
  static func launchConfiguration() -> SidecarLaunchConfiguration? {
    guard let directory = Bundle.main.resourceURL?.appending(path: "sidecar", directoryHint: .isDirectory),
      let executable = Bundle(url: directory.appending(path: "Freelens Sidecar.app"))?.executableURL,
      FileManager.default.isExecutableFile(atPath: executable.path(percentEncoded: false))
    else { return nil }
    return SidecarLaunchConfiguration(executableURL: executable)
  }
}
