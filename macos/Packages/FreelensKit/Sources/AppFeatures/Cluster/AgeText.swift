/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import KubeKit
import SwiftUI

/// The age of an object, which keeps counting: `KubeObjectAge` of the Electron app. The tooltip has
/// the time of the creation.
public struct AgeText: View {
  let creationTimestamp: String?
  let compact: Bool
  let showsTooltip: Bool

  public init(creationTimestamp: String?, compact: Bool = true, showsTooltip: Bool = true) {
    self.creationTimestamp = creationTimestamp
    self.compact = compact
    self.showsTooltip = showsTooltip
  }

  /// How often the text changes (`computeUpdateInterval` of `ReactiveDuration`): every second for
  /// the first ten minutes, and in the long format for the first three hours, else every minute.
  static func updateInterval(age: TimeInterval, compact: Bool) -> TimeInterval {
    let minutes = Int((age / 60).rounded(.down))
    if minutes < 10 { return 1 }
    if compact { return 60 }
    return minutes < 60 * 3 ? 1 : 60
  }

  public var body: some View {
    let created = creationTimestamp.flatMap(Self.parse)
    let interval = Self.updateInterval(age: created.map { Date().timeIntervalSince($0) } ?? 0, compact: compact)
    TimelineView(.periodic(from: .now, by: interval)) { context in
      Text(KubeAge.text(creationTimestamp: creationTimestamp, now: context.date, compact: compact))
        .help(showsTooltip ? (created?.formatted(date: .complete, time: .standard) ?? "") : "")
    }
  }

  private static func parse(_ value: String) -> Date? {
    let plain = ISO8601DateFormatter()
    if let date = plain.date(from: value) { return date }
    let fractional = ISO8601DateFormatter()
    fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    return fractional.date(from: value)
  }
}
