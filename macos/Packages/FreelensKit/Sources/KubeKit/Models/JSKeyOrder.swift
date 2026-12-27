/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation

/// The order in which JavaScript lists the keys of an object (`Object.keys`, `Object.entries`),
/// which Electron shows for labels, annotations, selectors and the data of config maps: first
/// the keys that are canonical array indices (`"0"`, or digits without a leading zero, up to
/// 4294967294), in numeric order, then the others in the order they came.
///
/// A decoded `[String: String]` has lost the order of the JSON, so the others are in byte order
/// of their UTF-8, which is the order the API server writes the keys of a map in (Go sorts them).
public enum JSKeyOrder {
  /// The value of a canonical array index key, or `nil` for any other key.
  static func arrayIndex(_ key: String) -> UInt32? {
    guard !key.isEmpty, key.utf8.allSatisfy({ (48...57).contains($0) }), key == "0" || !key.hasPrefix("0"),
      let value = UInt32(key), value != UInt32.max
    else { return nil }
    return value
  }

  /// The keys in the order of `Object.keys`.
  public static func keys<Value>(_ map: [String: Value]) -> [String] {
    var indices: [(UInt32, String)] = []
    var others: [String] = []
    for key in map.keys {
      if let index = arrayIndex(key) { indices.append((index, key)) } else { others.append(key) }
    }
    indices.sort { $0.0 < $1.0 }
    others.sort { Array($0.utf8).lexicographicallyPrecedes(Array($1.utf8)) }
    return indices.map(\.1) + others
  }

  /// The pairs in the order of `Object.entries`.
  public static func entries<Value>(_ map: [String: Value]) -> [(key: String, value: Value)] {
    keys(map).map { ($0, map[$0]!) }
  }
}
