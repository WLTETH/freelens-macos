/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation
import KubeKit
import Testing

@testable import AppFeatures

@MainActor
@Suite struct PodDebugActionsTests {
  private func pod(running: Bool) -> Pod {
    PodFixtures.pod(
      "web", spec: ["containers": [PodFixtures.container("app")], "ephemeralContainers": [PodFixtures.container("debug")]],
      status: [
        "phase": "Running",
        "ephemeralContainerStatuses": [
          running ? PodFixtures.status("debug", running: true) : PodFixtures.status("debug", terminated: ("Completed", 0))
        ],
      ])
  }

  @Test func offersTheButtonsOnlyForARunningEphemeralContainer() {
    #expect(PodDebugContainer.isRunning(pod(running: true), container: "debug"))
    #expect(!PodDebugContainer.isRunning(pod(running: false), container: "debug"))
    #expect(!PodDebugContainer.isRunning(pod(running: true), container: "app"))
  }

  @Test func hasNoActionsUntilTheDockSetsThem() {
    let actions = PodDebugActions()
    #expect(actions.attach == nil)
    #expect(actions.stop == nil)
  }

  @Test func warnsWhatStoppingNeeds() {
    #expect(PodDebugContainer.stopMessage("debug").hasPrefix("Stop debug? Its terminal sessions end"))
    #expect(PodDebugContainer.stopMessage("debug").hasSuffix("sh, readlink and kill in its image."))
  }
}
