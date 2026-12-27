/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation

/// The text of a logs file.
enum LogDownload {
  static func fileName(_ prefix: String, date: Date = Date()) -> String {
    let stamp = date.formatted(.iso8601.time(includingFractionalSeconds: true).year().month().day())
      .replacingOccurrences(of: ":", with: "-").replacingOccurrences(of: ".", with: "-")
    return "\(prefix)-\(stamp).log"
  }

  /// The lines that show. The colours of the pod tags are for the screen.
  static func visible(_ lines: [String], timestamps: Bool, combined: Bool) -> String {
    lines.map { line in
      let shown = timestamps ? line : LogLines.removingTimestamp(line)
      return combined ? ANSIText.plain(shown) : shown
    }.joined(separator: "\n")
  }

  struct Combined {
    var text: String
    var failed: [String]
    /// The pods whose older lines did not fit.
    var cut: [String]
  }

  private struct Read: Sendable {
    var lines: [String]
    var apiLines: Int
    var bytes: Int
    var cut: Bool
  }

  private static func read(
    _ source: LogSource, namespace: String, pod: String, query: LogQuery, limit: Int, tail: Int? = nil
  ) async throws -> Read {
    var query = query
    query.timestamps = true
    query.limitBytes = limit
    query.tailLines = tail
    let logs = try await source.logs(namespace: namespace, pod: pod, query: query)
    let bytes = logs.utf8.count
    var lines = LogLines.split(logs).filter { !$0.isEmpty }
    let cut = bytes >= limit
    // The API ends a longer log at the limit exactly, usually in the middle of a line.
    if cut, !logs.hasSuffix("\n"), !lines.isEmpty { lines.removeLast() }
    return Read(lines: lines, apiLines: lines.count { LogLines.timestamp($0) != nil }, bytes: bytes, cut: cut)
  }

  /// All logs of the pods of a combined tab (`downloadAllLogsForPods`): every pod gets a share of
  /// the limit, and the longer logs their most recent lines.
  static func combined(
    _ source: LogSource, namespace: String, pods: [String], query: LogQuery,
    limit: Int = LogLines.maximumDownloadBytes
  ) async -> Combined {
    var lines: [String: [String]] = [:]
    var failed: [String] = []
    var cut: [String] = []
    var long: [(pod: String, read: Read)] = []
    var wholeBytes = 0
    let share = limit / max(pods.count, 1)

    // One at a time: each answer can be large.
    for pod in pods {
      do {
        let first = try await read(source, namespace: namespace, pod: pod, query: query, limit: share)
        if first.cut {
          long.append((pod, first))
        } else {
          lines[pod] = first.lines
          wholeBytes += first.bytes
        }
      } catch {
        failed.append(pod)
      }
    }

    let budget = (limit - wholeBytes) / max(long.count, 1)
    for (pod, first) in long {
      var current = first
      var tail = 0
      do {
        for _ in 0..<2 where current.cut {
          let bytesPerLine = Double(current.bytes) / Double(max(current.apiLines, 1))
          tail = max(1, Int(Double(budget) * 0.9 / bytesPerLine))
          current = try await read(
            source, namespace: namespace, pod: pod, query: query, limit: budget, tail: tail)
        }
        lines[pod] = current.lines
        if current.cut || current.apiLines >= tail { cut.append(pod) }
      } catch {
        failed.append(pod)
      }
    }

    let merged = LogLines.merge(
      pods: pods.compactMap { pod in lines[pod].map { (pod, $0) } }, tagged: pods.count > 1)
    let text = merged.map { line in
      let plain = ANSIText.plain(line)
      return query.timestamps ? plain : LogLines.removingTimestamp(plain)
    }.joined(separator: "\n")
    return Combined(text: text, failed: failed, cut: cut)
  }

  static func name(_ pods: [String]) -> String {
    pods.count <= 3 ? pods.joined(separator: ", ") : "\(pods.prefix(2).joined(separator: ", ")) and \(pods.count - 2) more pods"
  }
}
