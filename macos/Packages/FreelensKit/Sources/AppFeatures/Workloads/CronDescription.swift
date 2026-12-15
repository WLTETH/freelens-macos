/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation

/// Spells out a cron schedule in English, as `cronstrue.toString(schedule, { verbose: true })` does for
/// the cron job pages of the Electron app. This is a port of the English, verbose, 12-hour part of
/// cronstrue 3: the expression parser with its validation, and the description of each field.
/// The other cronstrue options and languages are not ported.
enum CronDescription {
  /// What Electron shows when cronstrue rejects a schedule.
  static let unrecognized = "Unrecognized cron expression syntax"

  /// `humanizeSchedule`: the description, or `unrecognized` when the expression is not valid.
  static func humanize(_ expression: String) -> String {
    (try? describe(expression)) ?? unrecognized
  }

  /// The description of a cron expression. Throws a `CronError` for an expression cronstrue rejects.
  static func describe(_ expression: String) throws -> String {
    let parts = try CronParser(expression).parse()
    if parts[0] == "@reboot" { return "Run once, at startup" }
    let describer = CronDescriber(parts: parts)
    let text =
      describer.timeOfDay() + describer.dayOfMonth(parts[3]) + describer.dayOfWeek(parts[5])
      + describer.month() + describer.year()
    return text.prefix(1).uppercased() + text.dropFirst()
  }
}

struct CronError: Error, Equatable {
  let message: String
}

// MARK: - Text helpers

private func isOne(_ text: String) -> Bool { Double(text) == 1 }

/// JavaScript `parseInt(text, 10)`: the leading integer of a text, nil when it has none.
private func parseInt(_ text: String) -> Int? {
  let trimmed = text.drop(while: { $0.isWhitespace })
  var digits = ""
  for (index, character) in trimmed.enumerated() {
    if character.isASCII && character.isNumber {
      digits.append(character)
    } else if index == 0 && (character == "-" || character == "+") {
      digits.append(character)
    } else {
      break
    }
  }
  return Int(digits)
}

private func has(_ pattern: String, in text: String) -> Bool {
  text.range(of: pattern, options: .regularExpression) != nil
}

/// Replaces every match of a pattern with what the closure makes of it.
private func replacing(_ pattern: String, in text: String, with transform: (String) -> String) -> String {
  guard let regex = try? NSRegularExpression(pattern: pattern) else { return text }
  let range = NSRange(text.startIndex..., in: text)
  var result = text
  for match in regex.matches(in: text, range: range).reversed() {
    guard let swiftRange = Range(match.range, in: result) else { continue }
    result.replaceSubrange(swiftRange, with: transform(String(result[swiftRange])))
  }
  return result
}

/// JavaScript `text.replace("a", "b")` with a string: the first occurrence only.
private func replacingFirst(_ target: String, with replacement: String, in text: String) -> String {
  guard let range = text.range(of: target) else { return text }
  return text.replacingCharacters(in: range, with: replacement)
}

/// cronstrue `StringUtilities.format`: fills each `%s` with the next value.
private func format(_ template: String, _ values: String...) -> String {
  var rest = values[...]
  var result = ""
  var remaining = template[...]
  while let range = remaining.range(of: "%s") {
    result += remaining[..<range.lowerBound]
    result += rest.popFirst() ?? "undefined"
    remaining = remaining[range.upperBound...]
  }
  return result + remaining
}

private func padded(_ text: String) -> String {
  String(("00" + text).dropFirst(text.count))
}

private func split(_ text: String, _ separator: String) -> [String] {
  text.components(separatedBy: separator)
}

// MARK: - Parser

/// cronstrue `CronParser`: seven fields (seconds, minutes, hours, day of month, month, day of week, year).
private struct CronParser {
  let expression: String

  init(_ expression: String) { self.expression = expression }

  func parse() throws -> [String] {
    if expression == "@reboot" { return ["@reboot", "", "", "", "", "", ""] }
    var parts = try extractParts(expression.hasPrefix("@") ? special(expression) : expression)
    try normalize(&parts)
    try validate(parts)
    return parts
  }

  private func special(_ text: String) throws -> String {
    let known = [
      "@yearly": "0 0 1 JAN *", "@annually": "0 0 1 JAN *", "@monthly": "0 0 1 * *",
      "@weekly": "0 0 * * SUN", "@daily": "0 0 * * *", "@midnight": "0 0 * * *",
      "@hourly": "0 * * * *", "@reboot": "@reboot",
    ]
    guard let value = known[text] else { throw CronError(message: "Unknown special expression.") }
    return value
  }

  private func extractParts(_ text: String) throws -> [String] {
    if expression.isEmpty { throw CronError(message: "cron expression is empty") }
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    var parsed = trimmed.isEmpty ? [""] : split(trimmed, " ").filter { !$0.isEmpty }
    for index in parsed.indices where parsed[index].contains(",") {
      parsed[index] = sortedList(parsed[index])
    }
    switch parsed.count {
    case ..<5:
      let count = parsed.count
      throw CronError(
        message: "Expression has only \(count) part\(count == 1 ? "" : "s"). At least 5 parts are required.")
    case 5:
      parsed.insert("", at: 0)
      parsed.append("")
    case 6:
      if has(#"\d{4}$"#, in: parsed[5]) || parsed[4] == "?" || parsed[2] == "?" {
        parsed.insert("", at: 0)
      } else {
        parsed.append("")
      }
    case 7:
      break
    default:
      throw CronError(message: "Expression has \(parsed.count) parts; too many!")
    }
    return parsed
  }

  /// A list field with its empty items dropped and its numbers sorted, as cronstrue does.
  private func sortedList(_ field: String) -> String {
    var items = split(field, ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    if items.isEmpty { items.append("*") }
    func number(_ item: String) -> Double? { has(#"^[+-]?\d+(\.\d+)?$"#, in: item) ? Double(item) : nil }
    items = items.map { item in
      guard let value = number(item) else { return item }
      return value == value.rounded() ? String(Int(value)) : String(value)
    }
    return items.sorted { left, right in
      guard let a = number(left), let b = number(right) else { return false }
      return a < b
    }.joined(separator: ",")
  }

  private func normalize(_ parts: inout [String]) throws {
    parts = parts.map { $0.uppercased() }
    parts[3] = replacingFirst("?", with: "*", in: parts[3])
    parts[5] = replacingFirst("?", with: "*", in: parts[5])
    parts[2] = replacingFirst("?", with: "*", in: parts[2])
    for index in 0...2 where parts[index].hasPrefix("0/") {
      parts[index] = replacingFirst("0/", with: "*/", in: parts[index])
    }
    for index in [3, 4, 6] where parts[index].hasPrefix("1/") {
      parts[index] = replacingFirst("1/", with: "*/", in: parts[index])
    }
    // A day of week of 7 is Sunday.
    parts[5] = replacing(#"(^\d+)|([^#/\s\d]\d+)"#, in: parts[5]) { match in
      match.hasSuffix("7") && match.dropLast().allSatisfy({ !$0.isNumber }) && match.count <= 2
        ? String(match.dropLast()) + "0" : match
    }
    parts[5] = split(parts[5], ",").map { $0 == "L" ? "6" : $0 }.joined(separator: ",")

    let weekdayOffset = #"^\d{1,2}W[+-]\d{1,2}$"#
    if parts[3].contains("W"), parts[3].contains(",") || has(#"[-+]"#, in: parts[3]),
      !has(weekdayOffset, in: parts[3])
    {
      throw CronError(
        message:
          "The 'W' character can be specified only when the day-of-month is a single day, not a range or list of days."
      )
    }
    for (name, number) in [("SUN", 0), ("MON", 1), ("TUE", 2), ("WED", 3), ("THU", 4), ("FRI", 5), ("SAT", 6)] {
      parts[5] = parts[5].replacingOccurrences(of: name, with: String(number))
    }
    let months = ["JAN", "FEB", "MAR", "APR", "MAY", "JUN", "JUL", "AUG", "SEP", "OCT", "NOV", "DEC"]
    for (index, name) in months.enumerated() {
      parts[4] = parts[4].replacingOccurrences(of: name, with: String(index + 1))
    }
    if parts[0] == "0" { parts[0] = "" }
    if !has(#"\*|-|,|/"#, in: parts[2]), has(#"\*|/"#, in: parts[1]) || has(#"\*|/"#, in: parts[0]) {
      parts[2] += "-\(parts[2])"
    }
    for index in parts.indices {
      if parts[index].contains(",") {
        let kept = split(parts[index], ",").filter { !$0.isEmpty }.joined(separator: ",")
        parts[index] = kept.isEmpty ? "*" : kept
      }
      if parts[index] == "*/1" { parts[index] = "*" }
      if parts[index].contains("/"), !has(#"^\*|-|,"#, in: parts[index]) {
        let through: String? = [4: "12", 5: "6", 6: "9999"][index]
        if let through {
          let pieces = split(parts[index], "/")
          parts[index] = "\(pieces[0])-\(through)/\(pieces[1])"
        }
      }
    }
  }

  private func validate(_ parts: [String]) throws {
    let standard = #"0-9,\-*/"#
    try expectOnly(parts[0], standard)
    try expectOnly(parts[1], standard)
    try expectOnly(parts[2], standard)
    let dayOfMonth = replacing(#"^(\d{1,2}W)[+-]\d{1,2}$"#, in: parts[3]) {
      String($0.prefix(while: { $0 != "W" })) + "W"
    }
    try expectOnly(dayOfMonth, #"0-9,\-*/LW"#)
    try expectOnly(parts[4], standard)
    try expectOnly(parts[5], #"0-9,\-*/L#"#)
    try expectOnly(parts[6], standard)

    for part in parts {
      for item in split(part, ",") {
        let step = split(item, "/").dropFirst().first
        try assert(step == nil || !has(#"^0+$"#, in: step!), "step value must be greater than 0")
      }
    }
    try check(parts[0], 0...59, "seconds part must be >= 0 and <= 59")
    try check(parts[1], 0...59, "minutes part must be >= 0 and <= 59")
    try check(parts[2], 0...23, "hours part must be >= 0 and <= 23")
    try check(parts[3], 1...31, "DOM part must be >= 1 and <= 31")
    try check(parts[4], 1...12, "month part must be >= 1 and <= 12")
    for item in split(parts[5], ",") {
      if let hash = item.firstIndex(of: "#") {
        try assert(
          has(#"^[1-5]$"#, in: String(item[item.index(after: hash)...])), "DOW nth weekday must be >= 1 and <= 5")
      }
    }
    try check(parts[5], 0...6, "DOW part must be >= 0 and <= 6")
  }

  private func assert(_ condition: Bool, _ message: String) throws {
    if !condition { throw CronError(message: message) }
  }

  private func expectOnly(_ part: String, _ allowed: String) throws {
    guard let regex = try? NSRegularExpression(pattern: "[^\(allowed)]+", options: .caseInsensitive) else { return }
    let matches = regex.matches(in: part, range: NSRange(part.startIndex..., in: part))
      .compactMap { Range($0.range, in: part).map { String(part[$0]) } }
    if !matches.isEmpty {
      throw CronError(message: "Expression contains invalid values: '\(matches.joined(separator: ","))'")
    }
  }

  /// Every number of a field, a range counted by its ends, must be in the limits.
  private func check(_ field: String, _ limits: ClosedRange<Int>, _ message: String) throws {
    for item in split(field, ",") {
      var values: [Int] = []
      if let first = parseInt(item) {
        values.append(first)
        if let range = item.range(of: #"^\d+-(-?\d+)"#, options: .regularExpression) {
          let matched = String(item[range])
          if let dash = matched.firstIndex(of: "-"), let last = parseInt(String(matched[matched.index(after: dash)...]))
          {
            values.append(last)
          }
        }
      }
      for value in values { try assert(limits.contains(value), message) }
    }
  }
}

// MARK: - Describer

/// cronstrue `ExpressionDescriptor` with the English locale, verbose, 12-hour time.
private struct CronDescriber {
  let parts: [String]

  private typealias Text = (String) -> String
  private static let special = ["/", "-", ",", "*"]
  private static let days = ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"]
  private static let months = [
    "January", "February", "March", "April", "May", "June", "July", "August", "September", "October",
    "November", "December",
  ]

  private func hasSpecial(_ text: String) -> Bool { Self.special.contains { text.contains($0) } }

  private func removeLeadingComma(_ text: String) -> String {
    replacing(#"^[,،，、] ?"#, in: text) { _ in "" }
  }

  private func hasLeadingComma(_ text: String) -> Bool { has(#"^[,،，、]"#, in: text) }

  // MARK: Time of day

  func timeOfDay() -> String {
    let seconds = parts[0]
    let minutes = parts[1]
    let hours = parts[2]
    if !hasSpecial(minutes) && !hasSpecial(hours) && !hasSpecial(seconds) {
      return "At " + formatTime(hours, minutes, seconds)
    }
    if seconds.isEmpty, minutes.contains("-"), !minutes.contains(","), !minutes.contains("/"), !hasSpecial(hours) {
      let range = split(minutes, "-")
      return format(
        "Every minute between %s and %s", formatTime(hours, range[0], ""), formatTime(hours, range[1], ""))
    }
    if seconds.isEmpty, hours.contains(","), !hours.contains("-"), !hours.contains("/"), !hasSpecial(minutes) {
      let list = split(hours, ",")
      var text = "At"
      for (index, hour) in list.enumerated() {
        if !text.isEmpty { text += " " }
        text += formatTime(hour, minutes, "")
        if index < list.count - 2 { text += "," }
        if index == list.count - 2 { text += " and" }
      }
      return text
    }
    var text = secondsDescription()
    let minutesText = minutesDescription()
    let hoursText = hoursDescription()
    if !text.isEmpty && !minutesText.isEmpty { text += ", " }
    text += minutesText
    if minutesText == hoursText { return text }
    if !text.isEmpty && !hoursText.isEmpty { text += ", " }
    return text + hoursText
  }

  private func secondsDescription() -> String {
    segment(
      parts[0], all: "every second", single: { $0 },
      increment: { format(isOne($0) ? "every %s second" : "every %s seconds", $0) },
      range: { _ in "seconds %s through %s past the minute" },
      description: { value in
        value == "0" ? "" : (isOne(value) ? "at %s second past the minute" : "at %s seconds past the minute")
      }, limits: 0...59)
  }

  private func minutesDescription() -> String {
    segment(
      parts[1], all: "every minute", single: { $0 },
      increment: { format(isOne($0) ? "every %s minute" : "every %s minutes", $0) },
      range: { _ in "minutes %s through %s past the hour" },
      description: { value in
        if value == "0" && !parts[2].contains("/") && parts[0].isEmpty { return "every hour" }
        if value == "0" { return "on the hour" }
        return isOne(value) ? "at %s minute past the hour" : "at %s minutes past the hour"
      }, limits: 0...59)
  }

  private func hoursDescription() -> String {
    let expression = parts[2]
    var rangeEnds: [(value: String, index: Int)] = []
    var hourIndex = 0
    for range in split(split(expression, "/")[0], ",") {
      let pieces = split(range, "-")
      if pieces.count == 2 { rangeEnds.append((pieces[1], hourIndex + 1)) }
      hourIndex += pieces.count
    }
    nonisolated(unsafe) var evaluation = 0
    return segment(
      expression, all: "every hour",
      single: { value in
        let isRangeEnd = rangeEnds.contains { $0.value == value && $0.index == evaluation } && parts[1] != "0"
        evaluation += 1
        return isRangeEnd ? formatTime(value, "59", "") : formatTime(value, "0", "")
      },
      increment: { format(isOne($0) ? "every %s hour" : "every %s hours", $0) },
      range: { _ in "between %s and %s" }, description: { _ in "at %s" }, limits: 0...23)
  }

  // MARK: Day of week, month, day of month, year

  func dayOfWeek(_ expression: String) -> String {
    if expression == "*" { return "" }
    let items = split(expression, ",")
    let nthOrLast = items.filter { $0.contains("#") || $0.contains("L") }
    let plain = items.filter { !($0.contains("#") || $0.contains("L")) }
    if !plain.isEmpty, nthOrLast.contains(where: { $0.contains("#") }) {
      let nth = dayOfWeek(nthOrLast.joined(separator: ","))
      return dayOfWeek(plain.joined(separator: ",")) + " and " + removeLeadingComma(nth)
    }
    let last = items.filter { $0.contains("L") }
    let other = items.filter { !$0.contains("L") }
    if !last.isEmpty && !other.isEmpty {
      let lastText = dayOfWeek(last.joined(separator: ","))
      return dayOfWeek(other.joined(separator: ",")) + " and " + removeLeadingComma(lastText)
    }
    let dayOfMonthGiven = parts[3] != "*"
    return segment(
      expression, all: ", every day",
      single: { value in
        var expression = value
        if let hash = value.firstIndex(of: "#") {
          expression = String(value[..<hash])
        } else if value.contains("L") {
          expression = replacingFirst("L", with: "", in: value)
        }
        let index = parseInt(expression)
        var name = index.flatMap { Self.days.indices.contains($0) ? Self.days[$0] : nil } ?? "undefined"
        if let hash = value.firstIndex(of: "#") {
          let nth = String(value[value.index(after: hash)...])
          let ordinal = ["1": "first", "2": "second", "3": "third", "4": "fourth", "5": "fifth"][nth] ?? "null"
          name = ordinal + " " + name
        }
        return name
      },
      increment: { parseInt($0) == 1 ? "" : format(", every %s days of the week", $0) },
      range: { _ in ", %s through %s" },
      description: { value in
        if value.contains("#") { return ", on the %s of the month" }
        if value.contains("L") { return ", on the last %s of the month" }
        return dayOfMonthGiven ? ", and on %s" : ", only on %s"
      })
  }

  func month() -> String {
    segment(
      parts[4], all: "",
      single: { value in
        guard let number = parseInt(value), Self.months.indices.contains(number - 1) else { return "undefined" }
        return Self.months[number - 1]
      },
      increment: { parseInt($0) == 1 ? "" : format(", every %s months", $0) },
      range: { _ in ", %s through %s" }, description: { _ in ", only in %s" })
  }

  func dayOfMonth(_ given: String) -> String {
    var expression = given
    let items = split(expression, ",")
    if items.count > 1 {
      let isOffset: (String) -> Bool = { has(#"^L-\d{1,2}$"#, in: $0) }
      let offsets = items.filter(isOffset)
      let rest = items.filter { !isOffset($0) }
      let others = rest.filter { !$0.contains("L") } + rest.filter { $0.contains("L") }
      if !offsets.isEmpty {
        let pieces = (others.isEmpty ? [] : [others.joined(separator: ",")]) + offsets
        return pieces.map { dayOfMonth($0) }.filter { !$0.isEmpty }.enumerated()
          .map { $0.offset == 0 ? $0.element : " and " + removeLeadingComma($0.element) }.joined()
      }
      expression = others.joined(separator: ",")
    }
    switch expression {
    case "L":
      return ", on the last day of the month"
    case "WL", "LW":
      return ", on the last weekday of the month"
    default:
      break
    }
    let weekday = #"^(?:(\d{1,2})W|W(\d{1,2}))(?:([+-])(\d{1,2}))?$"#
    if let regex = try? NSRegularExpression(pattern: weekday),
      let match = regex.firstMatch(in: expression, range: NSRange(expression.startIndex..., in: expression))
    {
      func group(_ index: Int) -> String? {
        Range(match.range(at: index), in: expression).map { String(expression[$0]) }
      }
      let number = parseInt(group(1) ?? group(2) ?? "") ?? 0
      let name = number == 1 ? "first weekday" : format("weekday nearest day %s", String(number))
      guard let offset = group(4) else { return format(", on the %s of the month", name) }
      let unit = isOne(offset) ? "day" : "days"
      let direction = group(3) == "-" ? "before" : "after"
      return format(", %s \(unit) \(direction) the %s of the month", offset, name)
    }
    if let range = expression.range(of: #"L-(\d{1,2})"#, options: .regularExpression) {
      let offset = String(expression[range].dropFirst(2))
      return format(", %s \(isOne(offset) ? "day" : "days") before the last day of the month", offset)
    }
    if expression == "*" && parts[5] != "*" { return "" }
    return segment(
      expression, all: ", every day", single: { $0 == "L" ? "the last day" : $0 },
      increment: { $0 == "1" ? ", every day" : ", every %s days in a month" },
      range: { _ in ", between day %s and %s of the month" },
      description: { $0 == "L" ? ", on the last day of the month" : ", on day %s of the month" })
  }

  func year() -> String {
    segment(
      parts[6], all: "",
      single: { value in
        guard has(#"^\d+$"#, in: value), let number = Int(value) else { return value }
        return String(number < 100 ? 1900 + number : number)
      },
      increment: { format(isOne($0) ? ", every %s year" : ", every %s years", $0) },
      range: { _ in ", %s through %s" }, description: { _ in ", only in %s" })
  }

  // MARK: Segments

  /// cronstrue `getSegmentDescription`: a field that is a value, a list, a range or an increment.
  private func segment(
    _ expression: String, all: String, single: Text, increment: Text, range: Text, description: Text,
    limits: ClosedRange<Int>? = nil
  ) -> String {
    let hasIncrement = expression.contains("/")
    let hasRange = expression.contains("-")
    let hasList = expression.contains(",")
    if expression.isEmpty { return "" }
    if expression == "*" { return all }
    if !hasIncrement && !hasRange && !hasList {
      return format(description(expression), single(expression))
    }
    if hasList {
      let items = split(expression, ",")
      var content = ""
      for (index, item) in items.enumerated() {
        if index > 0 && items.count > 2 {
          content += ","
          if index < items.count - 1 { content += " " }
        }
        if index > 0 && items.count > 1 && (index == items.count - 1 || items.count == 2) {
          content += " and "
        }
        if item.contains("/") || item.contains("-") {
          let plainRange = item.contains("-") && !item.contains("/")
          var text = segment(
            item, all: all, single: single, increment: increment,
            range: plainRange ? { _ in ", %s through %s" } : range, description: description)
          if plainRange || index > 0 { text = removeLeadingComma(text) }
          content += text
        } else if !hasIncrement {
          content += single(item)
        } else {
          var text = segment(
            item, all: all, single: single, increment: increment, range: range, description: description)
          if index > 0 && !text.isEmpty { text = removeLeadingComma(text) }
          content += text
        }
      }
      return hasIncrement ? content : format(description(expression), content)
    }
    if hasIncrement {
      let pieces = split(expression, "/")
      var text = format(increment(pieces[1]), pieces[1])
      if pieces[0].contains("-") {
        let rangeText = rangeSegment(pieces[0], range: range, single: single)
        if !hasLeadingComma(rangeText) { text += ", " }
        text += rangeText
      } else if !pieces[0].contains("*") {
        let item = removeLeadingComma(format(description(pieces[0]), single(pieces[0])))
        text += format(", starting %s", item)
      }
      return text
        + wrapping(
          expression, limits: limits, all: all, single: single, increment: increment, range: range,
          description: description)
    }
    return rangeSegment(expression, range: range, single: single)
  }

  private func rangeSegment(_ expression: String, range: Text, single: Text) -> String {
    let ends = split(expression, "-")
    return format(range(expression), single(ends[0]), single(ends.count > 1 ? ends[1] : ""))
  }

  /// In verbose mode, a step that does not divide the field also lists the values it reaches,
  /// as in "every 7 minutes, 0, 7, 14, ... minutes past the hour".
  private func wrapping(
    _ expression: String, limits: ClosedRange<Int>?, all: String, single: Text, increment: Text, range: Text,
    description: Text
  ) -> String {
    guard let limits else { return "" }
    let pieces = split(expression, "/")
    guard let step = parseInt(pieces[1]), step > 1, pieces[0] == "*" else { return "" }
    if (limits.upperBound - limits.lowerBound + 1) % step == 0 { return "" }
    let values = stride(from: limits.lowerBound, through: limits.upperBound, by: step).map(String.init)
    if values.count < 2 { return "" }
    let text = segment(
      values.joined(separator: ","), all: all, single: single, increment: increment, range: range,
      description: description)
    return text.isEmpty ? "" : ", " + text
  }

  // MARK: Time

  private func formatTime(_ hourText: String, _ minuteText: String, _ secondText: String) -> String {
    guard var hour = parseInt(hourText), var minute = parseInt(minuteText) else { return "NaN:NaN" }
    if minute >= 60 {
      minute -= 60
      hour += 1
    } else if minute < 0 {
      minute += 60
      hour -= 1
    }
    if hour >= 24 { hour -= 24 } else if hour < 0 { hour += 24 }
    let period = hour >= 12 ? "PM" : "AM"
    if hour > 12 { hour -= 12 }
    if hour == 0 { hour = 12 }
    let seconds = secondText.isEmpty ? "" : ":" + padded(secondText)
    return "\(padded(String(hour))):\(padded(String(minute)))\(seconds) \(period)"
  }
}
