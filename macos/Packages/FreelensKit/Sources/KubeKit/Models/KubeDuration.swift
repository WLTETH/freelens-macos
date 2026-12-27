/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation

/// `formatDuration` of `packages/utility-features/utilities`: a duration in a short, readable form
/// such as `5m30s`, `28h` or `2y5d`.
public enum KubeDuration {
  // 400 Gregorian years have exactly 146097 days and 4800 months. The TypeScript uses these ratios
  // to split a duration into years, months and days, as moment did.
  private static let daysToMonths = 4800.0 / 146097.0
  private static let monthsToDays = 146097.0 / 4800.0
  private static let daysPerYear = 146097.0 / 400.0

  /// - Parameters:
  ///   - milliseconds: The duration. A negative one, or one that is not a number, gives `0s`.
  ///   - compact: Prefers length over precision, as the lists do.
  public static func format(milliseconds timeValue: Double, compact: Bool = true) -> String {
    guard timeValue.isFinite else { return "0s" }

    let asSeconds = timeValue / 1000
    let seconds = asSeconds.rounded(.down)
    let separator = compact ? "" : " "

    if seconds < 0 { return "0s" }
    if seconds < 60 * 2 { return "\(Int(seconds))s" }

    let totalSeconds = Int(seconds)
    let totalMinutes = totalSeconds / 60
    let totalHours = totalMinutes / 60
    let totalDays = totalHours / 24
    let monthsFromDays = (Double(totalDays) * daysToMonths).rounded(.down)
    let remainderSeconds = totalSeconds % 60
    let remainderMinutes = totalMinutes % 60
    let remainderHours = totalHours % 24
    let remainderDays = totalDays - Int((monthsFromDays * monthsToDays).rounded(.up))

    let minutes = Int((timeValue / 60000).rounded(.down))

    if minutes < 10 {
      return meaningful([minutes, remainderSeconds], ["m", "s"], separator)
    } else if minutes < 60 * 3 {
      if !compact { return meaningful([minutes, remainderSeconds], ["m", "s"], " ") }
      return "\(minutes)m"
    }

    let hours = Int((timeValue / 3_600_000).rounded(.down))

    if hours < 8 {
      return meaningful([hours, remainderMinutes], ["h", "m"], separator)
    } else if hours < 48 {
      if compact { return "\(hours)h" }
      return meaningful([hours, remainderMinutes], ["h", "m"], " ")
    }

    let days = Int((timeValue / 86_400_000).rounded(.down))

    if days < 8 {
      if compact { return meaningful([days, remainderHours], ["d", "h"], separator) }
      return meaningful([days, remainderHours, remainderMinutes], ["d", "h", "m"], " ")
    }

    let years = Int((timeValue / 86_400_000 / daysPerYear).rounded(.down))

    if years < 2 {
      if compact { return "\(days)d" }
      return meaningful([days, remainderHours, remainderMinutes], ["d", "h", "m"], " ")
    } else if years < 8 {
      if compact { return meaningful([years, remainderDays], ["y", "d"], separator) }
    }

    if compact { return "\(years)y" }
    return meaningful([years, remainderDays, remainderHours, remainderMinutes], ["y", "d", "h", "m"], " ")
  }

  private static func meaningful(_ values: [Int], _ suffixes: [String], _ separator: String) -> String {
    zip(values, suffixes).filter { $0.0 > 0 }.map { "\($0.0)\($0.1)" }.joined(separator: separator)
  }
}

/// The age of an object, as `getAge` of `KubeObject` and `KubeObjectAge` show it.
public enum KubeAge {
  /// The age at `now`. Without a creation time it is `<unknown>`, as `ReactiveDuration` shows it.
  public static func text(creationTimestamp: String?, now: Date = Date(), compact: Bool = true) -> String {
    guard let created = creationTimestamp.flatMap(KubeTime.parse) else { return "<unknown>" }
    return KubeDuration.format(milliseconds: now.timeIntervalSince(created) * 1000, compact: compact)
  }

  /// `getAge(humanize, compact, fromNow)` of `KubeObject`: a duration text, or the milliseconds
  /// between the creation and `now` (0 without a creation time) when `humanize` is false. With
  /// `fromNow` the text is relative to `now`, such as "2 hours ago".
  public static func getAge(
    creationTimestamp: String?, now: Date = Date(), humanize: Bool = true, compact: Bool = true,
    fromNow: Bool = false, locale: Locale = .current
  ) -> Value {
    let created = creationTimestamp.flatMap(KubeTime.parse)

    if fromNow {
      return .text(relativeTime(of: created ?? now, now: now, locale: locale))
    }
    let diff = created.map { now.timeIntervalSince($0) * 1000 } ?? 0
    return humanize ? .text(KubeDuration.format(milliseconds: diff, compact: compact)) : .milliseconds(diff)
  }

  public enum Value: Equatable, Sendable {
    case text(String)
    case milliseconds(Double)
  }

  /// `formatRelativeTime` of `packages/utility-features/utilities`: the unit is the largest of
  /// second, minute, hour, day, month (30 days) and year (365 days) that the difference reaches.
  public static func relativeTime(of date: Date, now: Date = Date(), locale: Locale = .current) -> String {
    let difference = date.timeIntervalSince(now) * 1000
    let magnitude = abs(difference)
    let second = 1000.0
    let minute = 60 * second
    let hour = 60 * minute
    let day = 24 * hour
    let month = 30 * day
    let year = 365 * day

    let (unit, size): (Calendar.Component, Double) =
      switch magnitude {
      case ..<minute: (.second, second)
      case ..<hour: (.minute, minute)
      case ..<day: (.hour, hour)
      case ..<month: (.day, day)
      case ..<year: (.month, month)
      default: (.year, year)
      }

    let formatter = RelativeDateTimeFormatter()
    formatter.locale = locale
    formatter.dateTimeStyle = .named
    formatter.unitsStyle = .full
    // `Math.round` rounds a half towards positive infinity.
    let amount = Int((difference / size + 0.5).rounded(.down))
    func part(_ component: Calendar.Component) -> Int? { unit == component ? amount : nil }
    return formatter.localizedString(
      from: DateComponents(
        year: part(.year), month: part(.month), day: part(.day), hour: part(.hour), minute: part(.minute),
        second: part(.second)))
  }
}
