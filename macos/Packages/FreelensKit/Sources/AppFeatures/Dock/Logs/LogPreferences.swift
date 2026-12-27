/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation
import SidecarClient

/// `logViewerPreferences` of `lens-user-store`: what new logs tabs start with.
struct LogPreferences: Equatable {
  var showTimestamps = false
  var showWordWrap = true
  var maxCombinedPods = CombinedLogsPods.default

  init(stored: JSONValue? = nil) {
    if case .bool(let value)? = stored?["showTimestamps"] { showTimestamps = value }
    if case .bool(let value)? = stored?["showWordWrap"] { showWordWrap = value }
    maxCombinedPods = CombinedLogsPods.clamp(stored?["maxCombinedLogsPods"])
  }

  /// The stored form, which leaves the defaults out (`toStore`).
  var stored: JSONValue? {
    var members: [String: JSONValue] = [:]
    if showTimestamps { members["showTimestamps"] = .bool(true) }
    if !showWordWrap { members["showWordWrap"] = .bool(false) }
    if maxCombinedPods != CombinedLogsPods.default {
      members["maxCombinedLogsPods"] = .number(Double(maxCombinedPods))
    }
    return members.isEmpty ? Optional.none : .object(members)
  }

  @MainActor static func read(_ resources: ClusterResources?) -> LogPreferences {
    LogPreferences(stored: resources?.userStore.state?["preferences"]?["logViewerPreferences"])
  }

  @MainActor static func write(_ resources: ClusterResources?, _ change: (inout LogPreferences) -> Void) {
    var next = read(resources)
    change(&next)
    resources?.userStore.update { state in
      var preferences = state["preferences"] ?? .object([:])
      preferences.set("logViewerPreferences", to: next.stored)
      state.set("preferences", to: preferences)
    }
  }

  @MainActor static func timeZone(_ resources: ClusterResources?) -> TimeZone {
    resources?.userStore.state?["preferences"]?["localeTimezone"]?.stringValue.flatMap(TimeZone.init(identifier:))
      ?? .current
  }
}
