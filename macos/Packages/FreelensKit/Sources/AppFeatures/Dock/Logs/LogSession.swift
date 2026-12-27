/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation
import KubeKit
import Observation

/// The logs of one tab (`LogStore` and `LogTabViewModel`): the lines of its pods, how far each was
/// read, and the requests for older and newer lines.
@MainActor
@Observable
final class LogSession {
  /// How far the lines of a pod have been read: the newest timestamp and the lines that carry it.
  private struct Cursor {
    var timestamp: Substring
    var lines: Set<String>
  }

  private struct Answer: Sendable {
    var pod: Pod
    var lines: [String]
  }

  private static let linesToLoad = 500

  private(set) var data: LogTabData
  /// `nil` until the first answer.
  private(set) var lines: [String]?
  /// The pods of the owner of the pod, for the choice of the pod.
  private(set) var ownerPods: [Pod] = []
  /// The pods of the workload of a combined tab.
  private(set) var workloadPods: [Pod] = []
  /// The pods whose lines show.
  private(set) var sourcePods: [Pod] = []
  private(set) var isPodMissing = false
  private(set) var failed = false

  var maxCombinedPods: Int = CombinedLogsPods.default
  @ObservationIgnored var onData: (LogTabData) -> Void = { _ in }
  @ObservationIgnored private let source: LogSource
  @ObservationIgnored private var cursors: [String: Cursor] = [:]
  @ObservationIgnored private var colors: [String: String] = [:]
  @ObservationIgnored private var lineCounts: [String: Int] = [:]
  /// A reload makes the requests before it void.
  @ObservationIgnored private var generation = 0
  @ObservationIgnored private var isRequesting = false

  init(data: LogTabData, source: LogSource) {
    self.data = data
    self.source = source
  }

  /// The pod the pickers are about. The first pod of a workload stands for all of them.
  var pod: Pod? {
    data.combined ? sourcePods.first : sourcePods.first { $0.id == data.selectedPodId }
  }

  func update(_ change: (inout LogTabData) -> Void) {
    change(&data)
    onData(data)
  }

  private func refreshPods() async throws {
    let labels = data.combined ? data.podSelector : []
    let pods = try await source.pods(namespace: data.namespace, labels: labels)
    let owned = pods.filter { pod in
      !labels.isEmpty || pod.ownerReferences.contains { $0.uid == data.owner?.uid }
    }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    if data.combined {
      workloadPods = owned
      sourcePods = Array(owned.prefix(maxCombinedPods))
    } else {
      let selected = pods.first { $0.id == data.selectedPodId }
      sourcePods = selected.map { [$0] } ?? []
      ownerPods = data.owner == nil ? selected.map { [$0] } ?? [] : owned
    }
    isPodMissing = sourcePods.isEmpty
  }

  // MARK: Loading

  private func clear() {
    generation += 1
    isRequesting = false
    lines = nil
    failed = false
    cursors = [:]
    colors = [:]
    lineCounts = [:]
  }

  /// Reads the logs again from the start (`reload`).
  func reload() async {
    clear()
    await loadOlder()
  }

  /// Asks every pod for the lines it has in the tab and some more (`load`).
  func loadOlder() async {
    // A full tab holds no older line.
    if (lines?.count ?? 0) >= LogLines.maximum { return }
    // It supersedes a refresh under way.
    generation += 1
    isRequesting = false
    let counts = lineCounts
    await request { pod, podCount in
      let share =
        podCount <= 1 ? LogLines.maximum : max(Self.linesToLoad, LogLines.maximum / podCount)
      return (min((counts[pod.id] ?? 0) + Self.linesToLoad, share), nil)
    } apply: { answers, tagged in
      let oldLines = self.lines ?? []
      let oldCursors = self.cursors
      self.cursors = [:]
      self.lineCounts = [:]
      let new = self.newLines(answers, tagged: tagged)
      // A pod that brought no line keeps its place.
      for (id, cursor) in oldCursors where self.cursors[id] == nil {
        self.cursors[id] = cursor
        self.lineCounts[id] = counts[id] ?? 0
      }
      self.lines = LogLines.newest(Self.withOlder(oldLines, new, answers))
    }
  }

  /// The lines of the tab that an answer does not reach, in front of it: the log of a container can
  /// be rotated, and the answer then starts later than the tab.
  private static func withOlder(_ old: [String], _ answer: [String], _ answers: [Answer]) -> [String] {
    let starts = answers.compactMap { LogLines.firstTimestamp($0.lines) }
    guard let start = starts.max(by: LogLines.isEarlier) else { return old.isEmpty ? answer : old }
    let older = LogLines.before(old, start, again: Set(answer))
    return older.isEmpty ? answer : LogLines.merge(older, with: answer)
  }

  /// Asks every pod for the lines that follow its last one (`loadMore`).
  func loadNewer() async {
    guard lines != nil, !failed else { return }
    let cursors = cursors
    await request { pod, _ in
      guard let cursor = cursors[pod.id] else { return (Self.linesToLoad, nil) }
      return (nil, Self.sinceTime(cursor.timestamp))
    } apply: { answers, tagged in
      let new = self.newLines(answers, tagged: tagged)
      guard !new.isEmpty else { return }
      self.lines = LogLines.newest(LogLines.merge(self.lines ?? [], with: new))
    }
  }

  /// The API takes `sinceTime` to the second.
  private static func sinceTime(_ stamp: Substring) -> String {
    let time = LogLines.milliseconds(stamp).map { Date(timeIntervalSince1970: Double($0 / 1000)) } ?? Date()
    return time.formatted(.iso8601)
  }

  private func request(
    _ parameters: @escaping (Pod, Int) -> (tailLines: Int?, sinceTime: String?),
    apply: ([Answer], Bool) -> Void
  ) async {
    guard !isRequesting else { return }
    isRequesting = true
    let mine = generation
    defer { if mine == generation { isRequesting = false } }
    do {
      try await refreshPods()
      guard mine == generation, !sourcePods.isEmpty else { return }
      let pods = sourcePods
      let queries = pods.map { pod in
        let (tail, since) = parameters(pod, pods.count)
        return (
          pod,
          LogQuery(
            container: data.selectedContainer, previous: data.showPrevious, tailLines: tail, sinceTime: since))
      }
      let source = source
      let namespace = data.namespace
      var answers: [Int: Answer] = [:]
      var failures: [Error] = []
      await withTaskGroup(of: (Int, Result<Answer, Error>).self) { group in
        var next = 0
        func add() {
          guard next < queries.count else { return }
          let (index, (pod, query)) = (next, queries[next])
          next += 1
          group.addTask {
            do {
              let logs = try await source.logs(namespace: namespace, pod: pod.name, query: query)
              return (index, .success(Answer(pod: pod, lines: LogLines.split(logs))))
            } catch {
              return (index, .failure(error))
            }
          }
        }
        for _ in 0..<LogLines.concurrentRequests { add() }
        for await (index, result) in group {
          switch result {
          case .success(let answer): answers[index] = answer
          case .failure(let error): failures.append(error)
          }
          add()
        }
      }
      guard mine == generation, !Task.isCancelled else { return }
      // Only when every pod failed; one that is just gone does not blank the others.
      if answers.isEmpty, let error = failures.first { throw error }
      apply(answers.sorted { $0.key < $1.key }.map(\.value), pods.count > 1)
    } catch {
      guard mine == generation, !Task.isCancelled else { return }
      failed = true
      lines = Self.describe(error)
    }
  }

  private static func describe(_ error: Error) -> [String] {
    if case KubeError.status(let status) = error {
      return ["Failed to load logs: \(status.message)", "Reason: \(status.reason) (\(status.code))"]
    }
    return ["Failed to load logs: \(EditorFailure.describe(error))"]
  }

  /// The lines of every pod that follow its cursor, merged in the order of time.
  private func newLines(_ answers: [Answer], tagged: Bool) -> [String] {
    for answer in answers where colors[answer.pod.name] == nil {
      colors[answer.pod.name] = LogLines.podColors[colors.count % LogLines.podColors.count]
    }
    var pods: [(pod: String, lines: [String])] = []
    for answer in answers {
      let id = answer.pod.id
      var cursor = cursors[id]
      let last = cursor?.timestamp
      var isNew = cursor == nil
      var new: [String] = []
      var apiLines = 0
      for line in answer.lines {
        if let stamp = LogLines.timestamp(line) {
          if let known = cursor {
            if LogLines.isEarlier(known.timestamp, stamp) {
              isNew = true
              cursor = Cursor(timestamp: stamp, lines: [line])
            } else if !LogLines.isEarlier(stamp, known.timestamp), !known.lines.contains(line) {
              isNew = true
              cursor?.lines.insert(line)
            } else {
              isNew = false
            }
          } else {
            isNew = true
            cursor = Cursor(timestamp: stamp, lines: [line])
          }
          if isNew { apiLines += 1 }
        }
        // A line without a timestamp continues the line before it.
        if isNew, !line.isEmpty || !new.isEmpty { new.append(line) }
      }
      // An answer since the second of the last line brings that line again, unless the file that
      // held it is gone.
      if let last, let first = LogLines.firstTimestamp(answer.lines), !new.isEmpty, LogLines.isEarlier(last, first) {
        new.insert(LogLines.missingMarker(first), at: 0)
      }
      if let cursor { cursors[id] = cursor }
      lineCounts[id, default: 0] += apiLines
      pods.append((answer.pod.name, new))
    }
    return LogLines.merge(pods: pods, tagged: tagged, colors: colors)
  }
}
