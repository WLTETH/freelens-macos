/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation
import KubeKit
import SidecarClient
import Yams

/// A YAML text that cannot be read, with the place of the problem.
struct YAMLError: Error, Equatable, CustomStringConvertible {
  var problem: String
  /// The line and column, from 1, when the parser knows them.
  var line: Int?
  var column: Int?

  var description: String {
    guard let line, let column else { return problem }
    return "\(problem) (\(line):\(column))"
  }
}

/// Reads YAML as `yaml.load` of js-yaml does with its default schema, the core schema of YAML 1.2:
/// only `true` and `false` are booleans, and there are no dates and no merge keys. The order of the
/// keys is kept, as a JavaScript object keeps it.
enum YAMLCodec {
  /// Every document of the text (`yaml.loadAll`).
  static func loadAll(_ text: String) throws(YAMLError) -> [KubeOrderedValue] {
    do {
      let parser = try Parser(yaml: prepared(text), resolver: .basic)
      var documents: [KubeOrderedValue] = []
      while let node = try parser.nextRoot() { documents.append(try value(of: node)) }
      return documents
    } catch let error as YAMLError {
      throw error
    } catch {
      throw describe(error)
    }
  }

  /// The one document of the text (`yaml.load`); an empty text is `null`.
  static func load(_ text: String) throws(YAMLError) -> KubeOrderedValue {
    let documents = try loadAll(text)
    guard documents.count <= 1 else { throw YAMLError(problem: "expected a single document in the stream") }
    return documents.first ?? .null
  }

  /// The text as js-yaml takes it: it ends with a line break, so that a last block scalar keeps
  /// its own, and a document can follow `...` without `---`, which libyaml refuses.
  private static func prepared(_ text: String) -> String {
    var lines = text.split(separator: "\n", omittingEmptySubsequences: false)
    func isMarker(_ line: Substring, _ marker: String) -> Bool {
      line.hasPrefix(marker) && (line.dropFirst(3).first.map(\.isWhitespace) ?? true)
    }
    var end: Int?
    for index in lines.indices {
      let line = lines[index]
      if isMarker(line, "...") {
        end = index
        continue
      }
      let content = line.drop(while: \.isWhitespace)
      guard let marker = end, !content.isEmpty, content.first != "#" else { continue }
      // In place of the `...`, so that the lines of errors stay where they are.
      if !isMarker(line, "---"), line.first != "%" { lines[marker] = "---" }
      end = nil
    }
    let joined = lines.joined(separator: "\n")
    return joined.utf8.last == 10 ? joined : joined + "\n"
  }

  private static func describe(_ error: Error) -> YAMLError {
    switch error as? YamlError {
    case .scanner(_, let problem, let mark, _), .parser(_, let problem, let mark, _),
      .composer(_, let problem, let mark, _):
      YAMLError(problem: problem, line: mark.line, column: mark.column)
    case .duplicatedKeysInMapping(let duplicates, _):
      YAMLError(problem: "duplicated mapping key: \(duplicates.joined(separator: ", "))")
    default:
      YAMLError(problem: "\(error)")
    }
  }

  /// Refuses a tag that is not of the core schema, such as `!foo` or `!!binary`.
  private static func check(_ tag: String, _ allowed: String, _ mark: Mark?) throws(YAMLError) {
    guard !["", "!", "tag:yaml.org,2002:\(allowed)"].contains(tag) else { return }
    throw YAMLError(problem: "unknown tag !<\(tag)>", line: mark?.line, column: mark?.column)
  }

  private static func value(of node: Yams.Node) throws -> KubeOrderedValue {
    switch node {
    case .scalar(let scalar):
      return try resolved(scalar)
    case .sequence(let sequence):
      try check(sequence.tag.description, "seq", sequence.mark)
      return .array(try sequence.map(value(of:)))
    case .mapping(let mapping):
      try check(mapping.tag.description, "map", mapping.mark)
      var members: [KubeOrderedValue.Member] = []
      for (key, child) in mapping {
        members.append(.init(try value(of: key).javaScriptString, try value(of: child)))
      }
      return .javaScriptObject(members)
    case .alias:
      throw YAMLError(problem: "unidentified alias")
    }
  }

  private static func resolved(_ scalar: Yams.Node.Scalar) throws(YAMLError) -> KubeOrderedValue {
    let tag = scalar.tag.description
    let text = scalar.string
    let isPlain = scalar.style == .plain || scalar.style == .any
    // Without a tag only a plain scalar is anything but a string.
    if tag.isEmpty { return isPlain ? core(text) : .string(text) }
    if tag == "!" || tag == "tag:yaml.org,2002:str" { return .string(text) }
    // An explicit tag takes only a text of its own kind.
    switch (tag.replacingOccurrences(of: "tag:yaml.org,2002:", with: ""), core(text)) {
    case ("int", .number(let number)) where text.wholeMatch(of: integer) != nil: return .number(number)
    case ("float", .number(let number)): return .number(number)
    case ("bool", .bool(let flag)): return .bool(flag)
    case ("null", .null): return .null
    default:
      throw YAMLError(
        problem: "cannot resolve a node with !<\(tag)> explicit tag", line: scalar.mark?.line,
        column: scalar.mark?.column)
    }
  }

  /// The value of a plain scalar by the core schema.
  private static func core(_ text: String) -> KubeOrderedValue {
    switch text {
    case "", "~", "null", "Null", "NULL": .null
    case "true", "True", "TRUE": .bool(true)
    case "false", "False", "FALSE": .bool(false)
    default: number(text).map(KubeOrderedValue.number) ?? .string(text)
    }
  }

  private static var integer: Regex<Substring> { /0o[0-7]+|0x[0-9a-fA-F]+|[-+]?[0-9]+/ }
  private static var float: Regex<(Substring, Substring?, Substring?, Substring?)> {
    /[-+]?[0-9]+(\.[0-9]*)?([eE][-+]?[0-9]+)?|[-+]?\.[0-9]+([eE][-+]?[0-9]+)?/
  }

  /// The number of a plain scalar by the core schema, or `nil` for any other text.
  private static func number(_ text: String) -> Double? {
    switch text {
    case ".inf", ".Inf", ".INF", "+.inf", "+.Inf", "+.INF": return .infinity
    case "-.inf", "-.Inf", "-.INF": return -.infinity
    case ".nan", ".NaN", ".NAN": return .nan
    default: break
    }
    var result: Double?
    if text.wholeMatch(of: integer) != nil {
      if text.hasPrefix("0o") {
        result = radix(text.dropFirst(2), 8)
      } else if text.hasPrefix("0x") {
        result = radix(text.dropFirst(2), 16)
      } else {
        result = Double(text)
      }
    } else if text.wholeMatch(of: float) != nil {
      result = Double(text.hasSuffix(".") ? String(text.dropLast()) : text.replacingOccurrences(of: ".e", with: "e"))
    }
    return result?.isFinite == true ? result : nil
  }

  private static func radix(_ digits: Substring, _ base: Double) -> Double {
    digits.reduce(0) { $0 * base + Double($1.hexDigitValue ?? 0) }
  }
}

extension KubeOrderedValue {
  /// An object with its keys in the order JavaScript lists them: array indices first, by number.
  static func javaScriptObject(_ members: [Member]) -> KubeOrderedValue {
    func index(_ key: String) -> UInt32? {
      guard let value = UInt32(key), value != .max, String(value) == key else { return nil }
      return value
    }
    let indices = members.filter { index($0.key) != nil }.sorted { index($0.key)! < index($1.key)! }
    return .object(indices + members.filter { index($0.key) == nil })
  }

  /// The value as the key of a JavaScript object.
  fileprivate var javaScriptString: String {
    switch self {
    case .string(let text): text
    case .null: "null"
    case .bool(let flag): flag ? "true" : "false"
    case .number(let number):
      number.rounded() == number && abs(number) < 1e21 ? String(format: "%.0f", number) : "\(number)"
    case .array, .object: KubeYAML.dump(ordered: self).trimmingCharacters(in: .newlines)
    }
  }

  subscript(key: String) -> KubeOrderedValue? {
    guard case .object(let members) = self else { return nil }
    return members.first { $0.key == key }?.value
  }

  var stringValue: String? {
    if case .string(let text) = self { text } else { nil }
  }

  var isObject: Bool {
    if case .object = self { true } else { false }
  }

  /// Sets a member, at its place when the object has the key and at the end when not. `nil` removes
  /// it. A value that is not an object stays as it is.
  mutating func set(_ key: String, _ value: KubeOrderedValue?) {
    guard case .object(var members) = self else { return }
    if let index = members.firstIndex(where: { $0.key == key }) {
      if let value { members[index].value = value } else { members.remove(at: index) }
    } else if let value {
      members.append(.init(key, value))
    }
    self = .object(members)
  }

  /// Compact JSON in the order of the value, as `JSON.stringify` writes it.
  var json: String {
    var text = ""
    write(to: &text)
    return text
  }

  private func write(to text: inout String) {
    switch self {
    case .null: text += "null"
    case .bool(let flag): text += flag ? "true" : "false"
    case .number(let number):
      if !number.isFinite {
        text += "null"
      } else if number.rounded() == number && abs(number) < 1e21 {
        text += String(format: "%.0f", number)
      } else {
        text += "\(number)"
      }
    case .string(let string): Self.quote(string, to: &text)
    case .array(let items):
      text += "["
      for (index, item) in items.enumerated() {
        if index > 0 { text += "," }
        item.write(to: &text)
      }
      text += "]"
    case .object(let members):
      text += "{"
      for (index, member) in members.enumerated() {
        if index > 0 { text += "," }
        Self.quote(member.key, to: &text)
        text += ":"
        member.value.write(to: &text)
      }
      text += "}"
    }
  }

  private static func quote(_ string: String, to text: inout String) {
    text += "\""
    for scalar in string.unicodeScalars {
      switch scalar {
      case "\"": text += "\\\""
      case "\\": text += "\\\\"
      case "\n": text += "\\n"
      case "\r": text += "\\r"
      case "\t": text += "\\t"
      default:
        if scalar.value < 0x20 {
          text += String(format: "\\u%04x", scalar.value)
        } else {
          text.unicodeScalars.append(scalar)
        }
      }
    }
    text += "\""
  }
}
