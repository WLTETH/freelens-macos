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
      let parser = try Parser(yaml: text, resolver: .basic)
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

  private static func value(of node: Yams.Node) throws -> KubeOrderedValue {
    switch node {
    case .scalar(let scalar):
      return resolved(scalar)
    case .sequence(let sequence):
      return .array(try sequence.map(value(of:)))
    case .mapping(let mapping):
      var members: [KubeOrderedValue.Member] = []
      for (key, child) in mapping {
        members.append(.init(try value(of: key).javaScriptString, try value(of: child)))
      }
      return .javaScriptObject(members)
    case .alias:
      throw YAMLError(problem: "unidentified alias")
    }
  }

  private static func resolved(_ scalar: Yams.Node.Scalar) -> KubeOrderedValue {
    let tag = scalar.tag.description
    let text = scalar.string
    // An explicit tag decides; without one only a plain scalar is anything but a string.
    switch tag {
    case "": break
    case "tag:yaml.org,2002:int", "tag:yaml.org,2002:float":
      return number(text).map(KubeOrderedValue.number) ?? .string(text)
    case "tag:yaml.org,2002:bool": return .bool(text.lowercased() == "true")
    case "tag:yaml.org,2002:null": return .null
    default: return .string(text)
    }
    guard scalar.style == .plain || scalar.style == .any else { return .string(text) }
    switch text {
    case "", "~", "null", "Null", "NULL": return .null
    case "true", "True", "TRUE": return .bool(true)
    case "false", "False", "FALSE": return .bool(false)
    default: return number(text).map(KubeOrderedValue.number) ?? .string(text)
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
