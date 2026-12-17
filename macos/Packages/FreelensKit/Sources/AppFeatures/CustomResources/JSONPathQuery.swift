/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation
import KubeKit
import SidecarClient

/// The JSONPath of a printer column of a custom resource, in the dialect of kubectl
/// (`safeJSONPathValue` of `packages/utilities`): the leading `$` is optional, a key may hold `-`,
/// `/` and an escaped dot (`\.`), `[]` stands for `[0]`, and a trailing `..` does not count.
public enum JSONPathQuery {
  /// The value of `path` in `object`, or `nil` when there is none or the path does not parse. A path
  /// with a wildcard or a slice gives an array of every match, any other the first match.
  public static func value(_ path: String, in object: JSONValue) -> JSONValue? {
    guard let steps = parse(path) else { return nil }
    var nodes = [object]
    for step in steps {
      nodes = nodes.flatMap { step.apply(to: $0) }
      if nodes.isEmpty { break }
    }
    if steps.contains(where: \.isSlice) { return .array(nodes) }
    return nodes.first
  }

  // MARK: Steps

  enum Selector: Equatable {
    case name(String)
    case index(Int)
    case wildcard
    case slice(Int?, Int?, Int?)
    case filter(FilterExpression)
    case union([Selector])
  }

  struct Step: Equatable {
    var isDescendant: Bool
    var selector: Selector

    var isSlice: Bool {
      switch selector {
      case .wildcard, .slice: true
      default: false
      }
    }

    func apply(to node: JSONValue) -> [JSONValue] {
      let scopes = isDescendant ? JSONPathQuery.descendantsAndSelf(of: node) : [node]
      return scopes.flatMap { JSONPathQuery.select(selector, in: $0) }
    }
  }

  /// The node and everything below it, parents first, as the document order of the path.
  static func descendantsAndSelf(of node: JSONValue) -> [JSONValue] {
    var all = [node]
    switch node {
    case .array(let items): for item in items { all += descendantsAndSelf(of: item) }
    case .object(let members): for key in JSKeyOrder.keys(members) { all += descendantsAndSelf(of: members[key]!) }
    default: break
    }
    return all
  }

  static func children(of node: JSONValue) -> [JSONValue] {
    switch node {
    case .array(let items): items
    case .object(let members): JSKeyOrder.keys(members).map { members[$0]! }
    default: []
    }
  }

  static func select(_ selector: Selector, in node: JSONValue) -> [JSONValue] {
    switch selector {
    case .name(let name):
      return node[name].map { [$0] } ?? []
    case .index(let index):
      guard case .array(let items) = node else { return [] }
      let position = index < 0 ? items.count + index : index
      return items.indices.contains(position) ? [items[position]] : []
    case .wildcard:
      return children(of: node)
    case .slice(let start, let end, let step):
      guard case .array(let items) = node else { return [] }
      return slice(items, start, end, step)
    case .filter(let expression):
      return children(of: node).filter { expression.isTruthy(for: $0) }
    case .union(let selectors):
      return selectors.flatMap { select($0, in: node) }
    }
  }

  static func slice(_ items: [JSONValue], _ start: Int?, _ end: Int?, _ step: Int?) -> [JSONValue] {
    let count = items.count
    let step = step ?? 1
    guard step != 0 else { return [] }
    func clamp(_ value: Int, low: Int, high: Int) -> Int { min(max(value, low), high) }
    func resolve(_ value: Int?, default fallback: Int, low: Int, high: Int) -> Int {
      guard let value else { return fallback }
      return clamp(value < 0 ? value + count : value, low: low, high: high)
    }
    var result: [JSONValue] = []
    if step > 0 {
      var position = resolve(start, default: 0, low: 0, high: count)
      let stop = resolve(end, default: count, low: 0, high: count)
      while position < stop {
        result.append(items[position])
        position += step
      }
    } else {
      var position = resolve(start, default: count - 1, low: -1, high: count - 1)
      let stop = resolve(end, default: -1, low: -1, high: count - 1)
      while position > stop {
        result.append(items[position])
        position += step
      }
    }
    return result
  }

  // MARK: Parsing

  /// The steps of a path, after the conversion `convertKubectlJsonPathToNodeJsonPath` does.
  static func parse(_ path: String) -> [Step]? {
    var text = Substring(path)
    if text.hasPrefix("$") { text = text.dropFirst() }
    if text.hasPrefix(".") && !text.hasPrefix("..") { text = text.dropFirst() }
    var characters = Array(text)
    // A trailing `..` does not count.
    if characters.count >= 2, characters.suffix(2) == [".", "."] { characters.removeLast(2) }
    var steps: [Step] = []
    var position = 0
    var isFirst = true
    while position < characters.count {
      var isDescendant = false
      if characters[position] == "." {
        if position + 1 < characters.count, characters[position + 1] == "." {
          isDescendant = true
          position += 2
          // `...name` is `..name`.
          if position < characters.count, characters[position] == "." { position += 1 }
        } else {
          position += 1
        }
      } else if !isFirst && characters[position] != "[" {
        return nil
      }
      isFirst = false
      guard position < characters.count else { return nil }
      if characters[position] == "[" {
        guard let close = closingBracket(in: characters, from: position),
          let selector = parseBracket(String(characters[(position + 1)..<close]))
        else { return nil }
        steps.append(Step(isDescendant: isDescendant, selector: selector))
        position = close + 1
      } else if characters[position] == "*" {
        steps.append(Step(isDescendant: isDescendant, selector: .wildcard))
        position += 1
      } else {
        var name = ""
        while position < characters.count, characters[position] != ".", characters[position] != "[" {
          if characters[position] == "\\", position + 1 < characters.count {
            position += 1
          }
          name.append(characters[position])
          position += 1
        }
        guard !name.isEmpty else { return nil }
        steps.append(Step(isDescendant: isDescendant, selector: .name(name)))
      }
    }
    return steps
  }

  /// The index of the `]` that closes the `[` at `start`, skipping quotes and nested brackets.
  static func closingBracket(in characters: [Character], from start: Int) -> Int? {
    var depth = 0
    var quote: Character?
    var position = start
    while position < characters.count {
      let character = characters[position]
      if let open = quote {
        if character == "\\" { position += 1 } else if character == open { quote = nil }
      } else if character == "'" || character == "\"" {
        quote = character
      } else if character == "[" {
        depth += 1
      } else if character == "]" {
        depth -= 1
        if depth == 0 { return position }
      }
      position += 1
    }
    return nil
  }

  static func parseBracket(_ content: String) -> Selector? {
    let trimmed = content.trimmingCharacters(in: .whitespaces)
    if trimmed.isEmpty { return .index(0) }
    if trimmed == "*" { return .wildcard }
    if trimmed.hasPrefix("?") {
      var expression = trimmed.dropFirst().trimmingCharacters(in: .whitespaces)
      if expression.hasPrefix("("), expression.hasSuffix(")") {
        expression = String(expression.dropFirst().dropLast())
      }
      return FilterExpression.parse(expression).map(Selector.filter)
    }
    let parts = splitUnion(trimmed)
    if parts.count > 1 {
      let selectors = parts.compactMap(parseBracket)
      return selectors.count == parts.count ? .union(selectors) : nil
    }
    if let first = trimmed.first, first == "'" || first == "\"" {
      guard trimmed.count >= 2, trimmed.last == first else { return nil }
      return .name(unescape(String(trimmed.dropFirst().dropLast())))
    }
    if let index = Int(trimmed) { return .index(index) }
    if trimmed.contains(":") {
      let pieces = trimmed.split(separator: ":", omittingEmptySubsequences: false).map {
        $0.trimmingCharacters(in: .whitespaces)
      }
      guard pieces.count <= 3, pieces.allSatisfy({ $0.isEmpty || Int($0) != nil }) else { return nil }
      func number(_ index: Int) -> Int? { index < pieces.count ? Int(pieces[index]) : nil }
      return .slice(number(0), number(1), number(2))
    }
    return nil
  }

  /// Splits `'a','b'` or `0,1` at the commas outside quotes.
  private static func splitUnion(_ text: String) -> [String] {
    var parts: [String] = []
    var current = ""
    var quote: Character?
    for character in text {
      if let open = quote {
        current.append(character)
        if character == open { quote = nil }
      } else if character == "'" || character == "\"" {
        quote = character
        current.append(character)
      } else if character == "," {
        parts.append(current.trimmingCharacters(in: .whitespaces))
        current = ""
      } else {
        current.append(character)
      }
    }
    parts.append(current.trimmingCharacters(in: .whitespaces))
    return parts
  }

  /// A backslash in a key escapes the next character.
  static func unescape(_ text: String) -> String {
    var result = ""
    var escaped = false
    for character in text {
      if character == "\\" && !escaped {
        escaped = true
        continue
      }
      escaped = false
      result.append(character)
    }
    return result
  }
}

/// The expression of a filter, `?(@.type=='Ready')`.
indirect enum FilterExpression: Equatable {
  case or(FilterExpression, FilterExpression)
  case and(FilterExpression, FilterExpression)
  case not(FilterExpression)
  case compare(FilterOperand, String, FilterOperand)
  case operand(FilterOperand)

  static func parse(_ text: String) -> FilterExpression? {
    var parser = FilterParser(characters: Array(text))
    guard let expression = parser.or() else { return nil }
    parser.skipSpaces()
    return parser.position == parser.characters.count ? expression : nil
  }

  func isTruthy(for node: JSONValue) -> Bool {
    switch self {
    case .or(let left, let right): left.isTruthy(for: node) || right.isTruthy(for: node)
    case .and(let left, let right): left.isTruthy(for: node) && right.isTruthy(for: node)
    case .not(let inner): !inner.isTruthy(for: node)
    case .operand(let operand): FilterOperand.isTruthy(operand.value(of: node))
    case .compare(let left, let symbol, let right):
      FilterOperand.compare(left.value(of: node), symbol, right.value(of: node))
    }
  }
}

indirect enum FilterOperand: Equatable {
  case current([JSONPathQuery.Step])
  case literal(JSONValue)
  case group(FilterExpression)

  func value(of node: JSONValue) -> JSONValue? {
    switch self {
    case .literal(let value):
      return value
    case .group(let expression):
      return .bool(expression.isTruthy(for: node))
    case .current(let steps):
      var nodes = [node]
      for step in steps { nodes = nodes.flatMap { step.apply(to: $0) } }
      return nodes.first
    }
  }

  /// JavaScript truthiness of a value that may be missing.
  static func isTruthy(_ value: JSONValue?) -> Bool {
    switch value {
    case nil, .some(.null): false
    case .some(.bool(let flag)): flag
    case .some(.number(let number)): number != 0 && !number.isNaN
    case .some(.string(let text)): !text.isEmpty
    default: true
    }
  }

  /// The comparison of two values with the loose equality of JavaScript for numbers and strings.
  static func compare(_ left: JSONValue?, _ symbol: String, _ right: JSONValue?) -> Bool {
    func number(_ value: JSONValue?) -> Double? {
      switch value {
      case .some(.number(let number)): number
      case .some(.string(let text)): Double(text.trimmingCharacters(in: .whitespaces))
      case .some(.bool(let flag)): flag ? 1 : 0
      default: nil
      }
    }
    func equal() -> Bool {
      switch (left, right) {
      case (.some(.string(let a)), .some(.string(let b))): return a == b
      case (nil, nil), (.some(.null), nil), (nil, .some(.null)), (.some(.null), .some(.null)): return true
      case (nil, _), (_, nil), (.some(.null), _), (_, .some(.null)): return false
      default:
        if let a = number(left), let b = number(right) { return a == b }
        return left == right
      }
    }
    switch symbol {
    case "==", "===": return equal()
    case "!=", "!==": return !equal()
    default:
      if case .some(.string(let a)) = left, case .some(.string(let b)) = right {
        switch symbol {
        case "<": return a < b
        case "<=": return a <= b
        case ">": return a > b
        case ">=": return a >= b
        default: return false
        }
      }
      guard let a = number(left), let b = number(right) else { return false }
      switch symbol {
      case "<": return a < b
      case "<=": return a <= b
      case ">": return a > b
      case ">=": return a >= b
      default: return false
      }
    }
  }
}

private struct FilterParser {
  let characters: [Character]
  var position = 0

  init(characters: [Character]) {
    self.characters = characters
  }

  mutating func skipSpaces() {
    while position < characters.count, characters[position] == " " { position += 1 }
  }

  private func peek(_ text: String) -> Bool {
    let pattern = Array(text)
    return position + pattern.count <= characters.count && Array(characters[position..<(position + pattern.count)]) == pattern
  }

  mutating func or() -> FilterExpression? {
    guard var left = and() else { return nil }
    while true {
      skipSpaces()
      guard peek("||") else { return left }
      position += 2
      guard let right = and() else { return nil }
      left = .or(left, right)
    }
  }

  mutating func and() -> FilterExpression? {
    guard var left = comparison() else { return nil }
    while true {
      skipSpaces()
      guard peek("&&") else { return left }
      position += 2
      guard let right = comparison() else { return nil }
      left = .and(left, right)
    }
  }

  mutating func comparison() -> FilterExpression? {
    skipSpaces()
    if peek("!"), !peek("!=") {
      position += 1
      return comparison().map(FilterExpression.not)
    }
    guard let left = operand() else { return nil }
    skipSpaces()
    for symbol in ["===", "!==", "==", "!=", "<=", ">=", "<", ">"] where peek(symbol) {
      position += symbol.count
      guard let right = operand() else { return nil }
      return .compare(left, symbol, right)
    }
    return .operand(left)
  }

  mutating func operand() -> FilterOperand? {
    skipSpaces()
    guard position < characters.count else { return nil }
    let character = characters[position]
    if character == "(" {
      position += 1
      guard let inner = or() else { return nil }
      skipSpaces()
      guard position < characters.count, characters[position] == ")" else { return nil }
      position += 1
      return .group(inner)
    }
    if character == "@" {
      let start = position + 1
      var end = start
      var depth = 0
      var quote: Character?
      while end < characters.count {
        let next = characters[end]
        if let open = quote {
          if next == "\\" { end += 1 } else if next == open { quote = nil }
        } else if next == "'" || next == "\"" {
          quote = next
        } else if next == "[" {
          depth += 1
        } else if next == "]" {
          depth -= 1
        } else if depth == 0, " =!<>&|)".contains(next) {
          break
        }
        end += 1
      }
      position = min(end, characters.count)
      let path = String(characters[start..<position])
      guard let steps = JSONPathQuery.parse(path.isEmpty ? "" : path) else { return nil }
      return .current(steps)
    }
    if character == "'" || character == "\"" {
      position += 1
      var text = ""
      while position < characters.count, characters[position] != character {
        if characters[position] == "\\", position + 1 < characters.count { position += 1 }
        text.append(characters[position])
        position += 1
      }
      guard position < characters.count else { return nil }
      position += 1
      return .literal(.string(text))
    }
    var word = ""
    while position < characters.count, !" =!<>&|)".contains(characters[position]) {
      word.append(characters[position])
      position += 1
    }
    switch word {
    case "true": return .literal(.bool(true))
    case "false": return .literal(.bool(false))
    case "null": return .literal(.null)
    default: return Double(word).map { .literal(.number($0)) }
    }
  }
}

/// JSON as text, as JavaScript writes it, with the keys in the order of `Object.keys`.
public enum JSONText {
  /// `formatJSONValue` of `packages/utilities`: nothing for a missing value, the values of an array
  /// joined with a comma, an object as JSON, anything else as `String(value)`.
  public static func format(_ value: JSONValue?) -> String {
    switch value {
    case nil, .some(.null): ""
    case .some(.array(let items)): items.map { format($0) }.joined(separator: ", ")
    case .some(.object): stringify(value!)
    case .some(.string(let text)): text
    case .some(.bool(let flag)): flag ? "true" : "false"
    case .some(.number(let number)): numberText(number)
    }
  }

  /// `String(number)`: a whole number has no fraction.
  public static func numberText(_ number: Double) -> String {
    if number.isNaN { return "NaN" }
    if number.isInfinite { return number < 0 ? "-Infinity" : "Infinity" }
    if number.rounded() == number, abs(number) < 1e21 { return String(format: "%.0f", number == 0 ? 0 : number) }
    return "\(number)"
  }

  /// `JSON.stringify(value)`, or with `indent` spaces `JSON.stringify(value, null, indent)`.
  public static func stringify(_ value: JSONValue, indent: Int? = nil) -> String {
    var output = ""
    write(value, indent: indent, level: 0, to: &output)
    return output
  }

  private static func write(_ value: JSONValue, indent: Int?, level: Int, to output: inout String) {
    switch value {
    case .null: output += "null"
    case .bool(let flag): output += flag ? "true" : "false"
    case .number(let number): output += number.isFinite ? numberText(number) : "null"
    case .string(let text): output += quoted(text)
    case .array(let items):
      guard !items.isEmpty else {
        output += "[]"
        return
      }
      output += "["
      for (offset, item) in items.enumerated() {
        if offset > 0 { output += "," }
        newline(indent: indent, level: level + 1, to: &output)
        write(item, indent: indent, level: level + 1, to: &output)
      }
      newline(indent: indent, level: level, to: &output)
      output += "]"
    case .object(let members):
      guard !members.isEmpty else {
        output += "{}"
        return
      }
      output += "{"
      for (offset, entry) in JSKeyOrder.entries(members).enumerated() {
        if offset > 0 { output += "," }
        newline(indent: indent, level: level + 1, to: &output)
        output += quoted(entry.key) + (indent == nil ? ":" : ": ")
        write(entry.value, indent: indent, level: level + 1, to: &output)
      }
      newline(indent: indent, level: level, to: &output)
      output += "}"
    }
  }

  private static func newline(indent: Int?, level: Int, to output: inout String) {
    guard let indent else { return }
    output += "\n" + String(repeating: " ", count: indent * level)
  }

  static func quoted(_ text: String) -> String {
    var result = "\""
    for scalar in text.unicodeScalars {
      switch scalar {
      case "\"": result += "\\\""
      case "\\": result += "\\\\"
      case "\n": result += "\\n"
      case "\r": result += "\\r"
      case "\t": result += "\\t"
      case "\u{08}": result += "\\b"
      case "\u{0C}": result += "\\f"
      default:
        if scalar.value < 0x20 {
          result += String(format: "\\u%04x", scalar.value)
        } else {
          result.unicodeScalars.append(scalar)
        }
      }
    }
    return result + "\""
  }
}

extension String {
  /// `startCase` of es-toolkit: the words of the text, each with a capital first letter, with a space
  /// between them.
  var startCase: String {
    let words = matches(of: /\p{Lu}?\p{Ll}+|[0-9]+|\p{Lu}+(?!\p{Ll})/).map { String($0.output) }
    return words.map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: " ")
  }
}
