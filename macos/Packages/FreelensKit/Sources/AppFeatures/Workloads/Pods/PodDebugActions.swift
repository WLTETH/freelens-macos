/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import DesignSystem
import Foundation
import KubeKit
import Observation
import SwiftUI

/// The actions the debug container buttons of an ephemeral container call. Both need the dock: Attach
/// opens the terminal of the debug container, and Stop runs `kubectl exec` in main, which the cluster
/// API cannot do. The feature that provides them sets them, as it sets `ResourceActionSlots`; the
/// buttons show once they are set.
@MainActor
@Observable
public final class PodDebugActions {
  public static let shared = PodDebugActions()

  /// Opens a terminal in the running ephemeral container of a pod (`attach` of the debug dialog state).
  public var attach: (@MainActor (ResourceObjectRef, String) -> Void)?
  /// Stops the ephemeral container: its shell and its process (`POST /debug-containers/stop`).
  public var stop: (@MainActor (ResourceObjectRef, String) async throws -> Void)?

  public init() {}
}

enum PodDebugContainer {
  /// The message of the confirmation of Stop.
  static func stopMessage(_ container: String) -> String {
    "Stop \(container)? Its terminal sessions end, and the stopped container stays listed until the pod is deleted. Stopping needs sh, readlink and kill in its image."
  }

  /// Whether the buttons show: the ephemeral container is running.
  static func isRunning(_ pod: Pod, container: String) -> Bool {
    pod.status?.ephemeralContainerStatuses?.first { $0.name == container }?.state?.running != nil
  }
}

/// Attach and Stop under an ephemeral container (`DebugContainerActions`).
struct PodDebugContainerActions: View {
  let pod: Pod
  let container: String
  let context: ResourceContext
  var actions: PodDebugActions = .shared
  @State private var isStopping = false
  @State private var error = ""

  var body: some View {
    if PodDebugContainer.isRunning(pod, container: container), actions.attach != nil || actions.stop != nil {
      let reference = ResourceObjectRef(pod, clusterId: context.clusterId)
      VStack(alignment: .leading, spacing: 6) {
        HStack {
          if let attach = actions.attach {
            Button("Attach") {
              context.hideDetails()
              attach(reference, container)
            }
            .disabled(isStopping)
          }
          if let stop = actions.stop {
            Button(isStopping ? "Stopping..." : "Stop") {
              context.confirm.open(
                ConfirmRequest(
                  message: PodDebugContainer.stopMessage(container), labelOk: "Stop",
                  ok: {
                    isStopping = true
                    error = ""
                    defer { isStopping = false }
                    do { try await stop(reference, container) } catch { self.error = "\(error)" }
                  }))
            }
            .disabled(isStopping)
          }
        }
        if !error.isEmpty {
          Text(error)
            .foregroundStyle(StatusTone.error.text)
            .accessibilityAddTraits(.updatesFrequently)
        }
      }
      .padding(.bottom, 8)
    }
  }
}
