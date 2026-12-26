/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation
import KubeKit

/// Reads JSON with the keys of its objects in the order they come, which `JSONDecoder` loses. The
/// editor shows an object in the order the server wrote it, as the Electron app does.
struct OrderedJSON {
  struct Failure: Error {}

  private var bytes: [UInt8]
  private var position = 0

  static func parse(_ data: Data) throws -> KubeOrderedValue {
    var parser = OrderedJSON(bytes: Array(data))
    let value = try parser.value(depth: 0)
    parser.skipSpace()
    guard parser.position == parser.bytes.count else { throw Failure() }
    return value
  }

  private mutating func skipSpace() {
    while position < bytes.count, [0x20, 0x09, 0x0A, 0x0D].contains(bytes[position]) { position += 1 }
  }

  private mutating func take(_ byte: UInt8) -> Bool {
    skipSpace()
    guard position < bytes.count, bytes[position] == byte else { return false }
    position += 1
    return true
  }

  private mutating func word(_ word: String, _ value: KubeOrderedValue) throws -> KubeOrderedValue {
    guard bytes[position...].starts(with: Array(word.utf8)) else { throw Failure() }
    position += word.utf8.count
    return value
  }

  private mutating func value(depth: Int) throws -> KubeOrderedValue {
    guard depth < 500 else { throw Failure() }
    skipSpace()
    guard position < bytes.count else { throw Failure() }
    switch bytes[position] {
    case UInt8(ascii: "{"):
      position += 1
      var members: [KubeOrderedValue.Member] = []
      var places: [String: Int] = [:]
      if take(UInt8(ascii: "}")) { return .object([]) }
      repeat {
        skipSpace()
        let key = try string()
        guard take(UInt8(ascii: ":")) else { throw Failure() }
        let child = try value(depth: depth + 1)
        // A repeated key keeps its first place and its last value, as `JSON.parse`.
        if let place = places[key] {
          members[place].value = child
        } else {
          places[key] = members.count
          members.append(.init(key, child))
        }
      } while take(UInt8(ascii: ","))
      guard take(UInt8(ascii: "}")) else { throw Failure() }
      return .javaScriptObject(members)
    case UInt8(ascii: "["):
      position += 1
      var items: [KubeOrderedValue] = []
      if take(UInt8(ascii: "]")) { return .array([]) }
      repeat { items.append(try value(depth: depth + 1)) } while take(UInt8(ascii: ","))
      guard take(UInt8(ascii: "]")) else { throw Failure() }
      return .array(items)
    case UInt8(ascii: "\""): return .string(try string())
    case UInt8(ascii: "t"): return try word("true", .bool(true))
    case UInt8(ascii: "f"): return try word("false", .bool(false))
    case UInt8(ascii: "n"): return try word("null", .null)
    default:
      let start = position
      while position < bytes.count, "+-0123456789.eE".utf8.contains(bytes[position]) { position += 1 }
      guard let number = Double(String(decoding: bytes[start..<position], as: UTF8.self)) else { throw Failure() }
      return .number(number)
    }
  }

  private mutating func hexUnit() throws -> UInt16 {
    guard position + 4 <= bytes.count,
      let unit = UInt16(String(decoding: bytes[position..<position + 4], as: UTF8.self), radix: 16)
    else { throw Failure() }
    position += 4
    return unit
  }

  private mutating func string() throws -> String {
    guard position < bytes.count, bytes[position] == UInt8(ascii: "\"") else { throw Failure() }
    position += 1
    var result: [UInt8] = []
    while position < bytes.count {
      let byte = bytes[position]
      position += 1
      if byte == UInt8(ascii: "\"") { return String(decoding: result, as: UTF8.self) }
      guard byte == UInt8(ascii: "\\") else {
        result.append(byte)
        continue
      }
      guard position < bytes.count else { break }
      let escape = bytes[position]
      position += 1
      switch escape {
      case UInt8(ascii: "n"): result.append(0x0A)
      case UInt8(ascii: "t"): result.append(0x09)
      case UInt8(ascii: "r"): result.append(0x0D)
      case UInt8(ascii: "b"): result.append(0x08)
      case UInt8(ascii: "f"): result.append(0x0C)
      case UInt8(ascii: "u"):
        var units = [try hexUnit()]
        if UTF16.isLeadSurrogate(units[0]), bytes[position...].starts(with: Array("\\u".utf8)) {
          position += 2
          units.append(try hexUnit())
        }
        result += Array(String(decoding: units, as: UTF16.self).utf8)
      default: result.append(escape)
      }
    }
    throw Failure()
  }
}
