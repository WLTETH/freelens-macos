/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation
import KubeKit
import SidecarClient
import Synchronization
import Testing

@testable import AppFeatures

private final class PodServer: KubeTransport {
  private let recorded = Mutex<[String]>([])
  private let answers = Mutex<[String]>([])

  init(_ logs: [String]) { answers.withLock { $0 = logs } }

  var logPaths: [String] { recorded.withLock { $0 } }

  func send(_ request: KubeRequest) async throws -> KubeResponse {
    if request.path.contains("/log?") {
      recorded.withLock { $0.append(request.path) }
      let body = answers.withLock { $0.isEmpty ? "" : $0.removeFirst() }
      return KubeResponse(status: 200, body: Data(body.utf8))
    }
    let pod =
      #"{"metadata":{"name":"web","namespace":"d","uid":"u1"},"spec":{"containers":[{"name":"main"}]}}"#
    let list = #"{"kind":"PodList","apiVersion":"v1","metadata":{},"items":[\#(pod)]}"#
    return KubeResponse(status: 200, body: Data(list.utf8))
  }

  func stream(_ request: KubeRequest) async throws -> KubeStreamResponse {
    throw KubeError.invalidResponse("no watch")
  }
}

private func line(_ second: Int, _ text: String) -> String {
  "2026-01-01T00:00:\(second < 10 ? "0" : "")\(second).5Z \(text)"
}

@MainActor
@Suite struct LogTests {
  @Test func readsTimestamps() {
    #expect(LogLines.timestamp("2026-01-01T00:00:00.123456789Z x") == "2026-01-01T00:00:00.123456789Z")
    #expect(LogLines.timestamp("2026-01-01T00:00:00+02:00") != nil)
    #expect(LogLines.timestamp("12.5MB/40MB") == nil)
    #expect(LogLines.milliseconds("1970-01-01T00:00:01.5Z") == 1500)
    #expect(LogLines.milliseconds("2026-03-01T01:00:00+01:00") == LogLines.milliseconds("2026-03-01T00:00:00Z"))
    #expect(LogLines.removingTimestamp(line(1, "  two spaces")) == "  two spaces")
    #expect(LogLines.format("2024-03-09T13:30:00Z", in: TimeZone(identifier: "Europe/Warsaw")!) == "2024-03-09T14:30:00+01:00")
    #expect(LogLines.split("a\r\nb\rc\n") == ["a", "b", "c"])
  }

  @Test func mergesThePodsInTheOrderOfTime() {
    let merged = LogLines.merge(
      pods: [("a", [line(1, "a1"), "continued", line(3, "a3")]), ("b", [line(2, "b2")])], tagged: false)
    #expect(merged == [line(1, "a1"), "continued", line(2, "b2"), line(3, "a3")])
    #expect(LogLines.merge([line(1, "x"), line(4, "y")], with: [line(2, "z")]) == [line(1, "x"), line(2, "z"), line(4, "y")])
    #expect(LogLines.newest([line(1, "x"), "more", line(2, "y")], 2) == [line(2, "y")])
    #expect(ANSIText.plain(LogLines.merge(pods: [("a", [line(1, "x")])], tagged: true)[0]) == line(1, "[a] x"))
  }

  @Test func readsNewerLinesFromTheLastOneAndOlderLinesByCount() async throws {
    let server = PodServer([
      "\(line(1, "one"))\n\(line(2, "two"))\n", "\(line(2, "two"))\n\(line(3, "three"))\n",
      "\(line(1, "one"))\n\(line(2, "two"))\n\(line(3, "three"))\n",
    ])
    let client = KubeClient(transport: server)
    let data = LogTabData(owner: nil, selectedPodId: "u1", namespace: "d", selectedContainer: "main")
    let session = LogSession(data: data, source: LogSource { client })
    await session.reload()
    #expect(session.lines == [line(1, "one"), line(2, "two")])
    await session.loadNewer()
    #expect(session.lines == [line(1, "one"), line(2, "two"), line(3, "three")])
    await session.loadOlder()
    #expect(session.lines?.count == 3)
    #expect(server.logPaths.count == 3)
    #expect(server.logPaths[0].contains("container=main&previous=false&timestamps=true&tailLines=500"))
    #expect(server.logPaths[1].contains("sinceTime=2026-01-01T00%3A00%3A02Z"))
    #expect(server.logPaths[2].contains("tailLines=503"))
  }

  @Test func theStoredDataRoundTripsAsElectronKeepsIt() {
    var data = LogTabData(
      owner: .init(uid: "o", name: "web", kind: "Deployment"), selectedPodId: "u1", namespace: "d",
      selectedContainer: "main")
    data.combined = true
    data.podSelector = ["app=web"]
    #expect(LogTabData(stored: data.stored) == data)
    #expect(LogTabData(stored: .object(["namespace": "d"])) == nil)
    #expect(LogPreferences().stored == nil)
  }

  @Test func theTextViewAddsAndDropsOnlyWhatChanged() {
    let controller = LogTextController()
    var formatted: [String] = []
    let format: (String) -> String = { line in
      formatted.append(line)
      return line
    }
    controller.show(["a", "b", "c"], key: "k", format: format)
    formatted = []
    controller.show(["b", "c", "d"], key: "k", format: format)
    #expect(controller.shownText == "b\nc\nd\n")
    #expect(formatted == ["d"])
    controller.show(["x", "b", "c", "d"], key: "k", format: format)
    #expect(controller.shownText == "x\nb\nc\nd\n")
    #expect(controller.find("B") == 1)
  }

  @Test func olderLinesAreTheOnlyOnesWritten() {
    let controller = LogTextController()
    var formatted: [String] = []
    let format: (String) -> String = { line in
      formatted.append(line)
      return line
    }
    controller.show(["c", "d", "f"], key: "k", format: format)
    formatted = []
    // In front of the shown lines and, for the lines of another pod, between them.
    controller.show(["a", "b", "c", "d", "e", "f", "g"], key: "k", format: format)
    #expect(formatted == ["a", "b", "e", "g"])
    #expect(controller.shownText == "a\nb\nc\nd\ne\nf\ng\n")
  }

  @Test func readsTerminalColours() {
    let runs = ANSIText.runs("a \u{1B}[1;31mred\u{1B}[0m \u{1B}[38;5;30mteal\u{1B}[2K")
    #expect(runs.map(\.text) == ["a ", "red", " ", "teal"])
    #expect(runs[1].style.foreground == .palette(1) && runs[1].style.bold)
    #expect(runs[3].style.foreground == .palette(30))
  }
}
