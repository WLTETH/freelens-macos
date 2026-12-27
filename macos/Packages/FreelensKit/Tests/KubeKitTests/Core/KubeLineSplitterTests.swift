/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation
import Testing

@testable import KubeKit

@Suite struct KubeLineSplitterTests {
  func split(_ bytes: [UInt8]) async throws -> [String] {
    let (stream, continuation) = AsyncStream<UInt8>.makeStream()
    for byte in bytes { continuation.yield(byte) }
    continuation.finish()

    var lines: [String] = []
    for try await line in KubeLineSplitter.lines(of: stream) { lines.append(String(decoding: line, as: UTF8.self)) }
    return lines
  }

  @Test func splitsOnLFCRAndCRLFAndKeepsTheRest() async throws {
    #expect(try await split(Array("a\nb\rc\r\nd\n\n\ne".utf8)) == ["a", "b", "c", "d", "e"])
  }

  @Test func doesNotSplitOnNextLineOrSeparators() async throws {
    // U+0085, U+2028 and U+2029, which `AsyncBytes.lines` would split on.
    let line = #"{"type":"MODIFIED","object":{"data":"a\#u{85}b\#u{2028}c\#u{2029}d"}}"#

    #expect(try await split(Array((line + "\n").utf8)) == [line])
    #expect(try await split(Array(line.utf8)) == [line])
  }

  @Test func readsAnEventWithNextLineInItsDataAsOneEvent() async throws {
    let json = #"{"type":"MODIFIED","object":{"metadata":{"name":"a\#u{85}b","uid":"u","resourceVersion":"2"}}}"#
    let lines = try await split(Array((json + "\n").utf8))
    let event = try WatchEvent<TestPod>.parse(line: Data(lines[0].utf8), decoder: JSONDecoder())

    guard case .modified(let pod) = event else {
      Issue.record("not a MODIFIED event")
      return
    }
    #expect(pod.name == "a\u{85}b")
  }
}
