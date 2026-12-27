/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation

@testable import SidecarClient

/// The shared sample frames in `macos/contract/fixtures/`, which the TypeScript tests
/// decode too.
enum Fixtures {
  static let directory = URL(filePath: #filePath)
    .deletingLastPathComponent()  // SidecarClientTests
    .deletingLastPathComponent()  // Tests
    .deletingLastPathComponent()  // FreelensKit
    .deletingLastPathComponent()  // Packages
    .deletingLastPathComponent()  // macos
    .appending(path: "contract/fixtures")

  static let handshakeName = "handshake-pipe.json"

  static var frameNames: [String] {
    let names = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
    return names.filter { $0.hasSuffix(".json") && $0 != handshakeName }.sorted()
  }

  static func data(_ name: String) throws -> Data {
    try Data(contentsOf: directory.appending(path: name))
  }

  static func text(_ name: String) throws -> String {
    String(decoding: try data(name), as: UTF8.self)
  }

  static func json(_ name: String) throws -> JSONValue {
    try JSONValue.parse(try data(name))
  }

  static func frame(_ name: String) throws -> Frame {
    try Frame.decode(try data(name))
  }

  static var handshake: PipeHandshake {
    get throws { try PipeHandshake.decode(try data(handshakeName)) }
  }
}
