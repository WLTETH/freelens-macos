/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation

/// The lines of logs with the timestamps of the API, as `merge-pod-logs.ts` reads and merges them.
enum LogLines {
  /// A logs tab holds at most this many lines (`maxLogLines`).
  static let maximum = 100_000
  /// Requests of one tab that run at the same time (`maxConcurrentLogRequests`).
  static let concurrentRequests = 5
  /// What "All logs" of a combined tab reads at most (`maxCombinedLogsDownloadBytes`).
  static let maximumDownloadBytes = 32 * 1024 * 1024

  /// The colours of the pod names in a combined tab, of the 256 colour palette.
  static let podColors = ["38;5;30", "38;5;130", "38;5;129", "38;5;28", "38;5;27", "38;5;162"]

  /// The timestamp a line starts with, such as `2026-01-01T00:00:00.123456789Z`, followed by a
  /// space or the end of the line.
  static func timestamp(_ line: String) -> Substring? {
    var index = line.utf8.startIndex
    let text = line.utf8
    func digits(_ count: Int) -> Bool {
      for _ in 0..<count {
        guard index < text.endIndex, (48...57).contains(text[index]) else { return false }
        text.formIndex(after: &index)
      }
      return true
    }
    func take(_ character: Character) -> Bool {
      guard index < text.endIndex, text[index] == character.asciiValue else { return false }
      text.formIndex(after: &index)
      return true
    }
    guard digits(4), take("-"), digits(2), take("-"), digits(2), take("T"), digits(2), take(":"), digits(2),
      take(":"), digits(2)
    else { return nil }
    if take(".") {
      guard digits(1) else { return nil }
      while digits(1) {}
    }
    if !take("Z") {
      guard take("+") || take("-"), digits(2), take(":"), digits(2) else { return nil }
    }
    if index < text.endIndex, text[index] != 32, text[index] != 9 { return nil }
    return line[..<index]
  }

  /// The milliseconds of a timestamp since 1970, as `Date.parse` gives them.
  static func milliseconds(_ timestamp: Substring) -> Int64? {
    let bytes = Array(timestamp.utf8)
    guard bytes.count >= 20 else { return nil }
    func number(_ from: Int, _ count: Int) -> Int64 {
      bytes[from..<from + count].reduce(0) { $0 * 10 + Int64($1) - 48 }
    }
    let year = number(0, 4)
    let month = number(5, 2)
    let day = number(8, 2)
    guard (1...12).contains(month) else { return nil }
    // Days from 1970-01-01 of the civil date.
    let y = month <= 2 ? year - 1 : year
    let era = y / 400
    let yearOfEra = y - era * 400
    let dayOfYear = (153 * (month > 2 ? month - 3 : month + 9) + 2) / 5 + day - 1
    let days = era * 146097 + yearOfEra * 365 + yearOfEra / 4 - yearOfEra / 100 + dayOfYear - 719468
    var seconds = days * 86400 + number(11, 2) * 3600 + number(14, 2) * 60 + number(17, 2)
    var index = 19
    var fraction: Int64 = 0
    if bytes[index] == UInt8(ascii: ".") {
      index += 1
      var scale: Int64 = 100
      while index < bytes.count, (48...57).contains(bytes[index]) {
        fraction += (Int64(bytes[index]) - 48) * scale
        scale /= 10
        index += 1
      }
    }
    if index + 6 <= bytes.count, bytes[index] != UInt8(ascii: "Z") {
      let offset = number(index + 1, 2) * 3600 + number(index + 4, 2) * 60
      seconds -= bytes[index] == UInt8(ascii: "-") ? -offset : offset
    }
    return seconds * 1000 + fraction
  }

  /// Orders two timestamps: the milliseconds decide, below them the text does.
  static func isEarlier(_ a: Substring, _ b: Substring) -> Bool {
    if a == b { return false }
    if let left = milliseconds(a), let right = milliseconds(b), left != right { return left < right }
    return a < b
  }

  /// Splits an answer into lines. "\r\n" is one line break, and a "\r" alone starts a line too.
  static func split(_ logs: String) -> [String] {
    var bytes = logs.utf8[...]
    if bytes.last == 10 { bytes = bytes.dropLast() }
    if logs.utf8.last == 10, bytes.last == 13 { bytes = bytes.dropLast() }
    var lines: [String] = []
    var start = bytes.startIndex
    var index = start
    while index < bytes.endIndex {
      let byte = bytes[index]
      if byte == 10 || byte == 13 {
        lines.append(String(decoding: bytes[start..<index], as: UTF8.self))
        bytes.formIndex(after: &index)
        if byte == 13, index < bytes.endIndex, bytes[index] == 10 { bytes.formIndex(after: &index) }
        start = index
      } else {
        bytes.formIndex(after: &index)
      }
    }
    lines.append(String(decoding: bytes[start..<bytes.endIndex], as: UTF8.self))
    return lines
  }

  /// The line without its timestamp and the one space after it.
  static func removingTimestamp(_ line: String) -> String {
    guard let stamp = timestamp(line) else { return line }
    var rest = line[stamp.endIndex...]
    if rest.first == " " || rest.first == "\t" { rest = rest.dropFirst() }
    return String(rest)
  }

  private struct Timed {
    var timestamp: Substring
    var line: String
  }

  /// Every line with the timestamp it sorts by: its own, or that of the line before it.
  private static func timed(_ lines: some Sequence<String>) -> [Timed] {
    var last: Substring = ""
    return lines.map { line in
      last = timestamp(line) ?? last
      return Timed(timestamp: last, line: line)
    }
  }

  private static func merge(_ sources: [[Timed]]) -> [String] {
    var sources = sources.filter { !$0.isEmpty }
    var places = [Int](repeating: 0, count: sources.count)
    var merged: [String] = []
    merged.reserveCapacity(sources.reduce(0) { $0 + $1.count })
    while !sources.isEmpty {
      var winner = 0
      // Strictly older only: on a tie the earlier source keeps its turn.
      for index in sources.indices.dropFirst()
      where isEarlier(sources[index][places[index]].timestamp, sources[winner][places[winner]].timestamp) {
        winner = index
      }
      merged.append(sources[winner][places[winner]].line)
      places[winner] += 1
      if places[winner] >= sources[winner].count {
        sources.remove(at: winner)
        places.remove(at: winner)
      }
    }
    return merged
  }

  /// The colour of a pod that has none yet, from its name.
  static func color(of pod: String) -> String {
    let hash = pod.utf16.reduce(Int32(0)) { $0 &* 31 &+ Int32($1) }
    return podColors[Int(hash.magnitude) % podColors.count]
  }

  private static func tag(_ line: String, pod: String, color: String) -> String {
    let tag = "\u{1B}[\(color)m[\(pod)]\u{1B}[0m"
    guard let stamp = timestamp(line) else { return "\(tag) \(line)" }
    return "\(stamp) \(tag)\(line[stamp.endIndex...])"
  }

  /// Merges the lines of pods in the order of time, with the name of the pod on each when tagged.
  static func merge(pods: [(pod: String, lines: [String])], tagged: Bool, colors: [String: String] = [:]) -> [String] {
    merge(
      pods.map { pod, lines in
        let color = colors[pod] ?? color(of: pod)
        return timed(tagged ? lines.map { tag($0, pod: pod, color: color) } : lines)
      })
  }

  /// Adds new lines to those shown, keeping the order of time.
  static func merge(_ logs: [String], with new: [String]) -> [String] {
    if new.isEmpty { return logs }
    let newLines = timed(new)
    let oldest = newLines[0].timestamp
    var start = logs.count
    for index in logs.indices.reversed() {
      guard let stamp = timestamp(logs[index]) else { continue }
      if !isEarlier(oldest, stamp) { break }
      start = index
    }
    return logs[..<start] + merge([timed(logs[start...]), newLines])
  }

  /// The newest lines, starting at a line with a timestamp.
  static func newest(_ logs: [String], _ count: Int = maximum) -> [String] {
    guard logs.count > count else { return logs }
    var start = logs.count - count
    while start < logs.count, timestamp(logs[start]) == nil { start += 1 }
    return Array(logs[start...])
  }

  /// The lines older than `stamp` that a newer answer does not bring again.
  static func before(_ logs: [String], _ stamp: Substring, again: Set<String>) -> [String] {
    var kept: [String] = []
    var keeping = false
    for line in logs {
      if let own = timestamp(line) {
        if !isEarlier(own, stamp) { break }
        keeping = !again.contains(line)
      }
      if keeping { kept.append(line) }
    }
    return kept
  }

  static func firstTimestamp(_ lines: [String]) -> Substring? {
    for line in lines {
      if let stamp = timestamp(line) { return stamp }
    }
    return nil
  }

  static func missingMarker(_ stamp: Substring) -> String {
    "\(stamp) ⋯ Some lines may be missing here: the log was rotated or the container restarted between two refreshes."
  }

  /// `formatInTimeZone`: `2024-03-09T14:30:00+01:00`, and `Z` for no offset.
  static func format(_ stamp: Substring, in zone: TimeZone) -> String {
    guard let milliseconds = milliseconds(stamp) else { return String(stamp) }
    let seconds = milliseconds >= 0 ? milliseconds / 1000 : (milliseconds - 999) / 1000
    let offset = zone.secondsFromGMT(for: Date(timeIntervalSince1970: Double(seconds)))
    var time = time_t(seconds + Int64(offset))
    var parts = tm()
    gmtime_r(&time, &parts)
    func two(_ value: Int32) -> String { value < 10 ? "0\(value)" : "\(value)" }
    var text = "\(parts.tm_year + 1900)-\(two(parts.tm_mon + 1))-\(two(parts.tm_mday))"
    text += "T\(two(parts.tm_hour)):\(two(parts.tm_min)):\(two(parts.tm_sec))"
    if offset == 0 { return text + "Z" }
    let minutes = Int32(abs(offset) / 60)
    return text + (offset < 0 ? "-" : "+") + "\(two(minutes / 60)):\(two(minutes % 60))"
  }
}
