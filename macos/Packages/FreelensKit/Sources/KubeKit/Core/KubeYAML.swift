/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation
import SidecarClient

/// The YAML that Electron shows for a value: `yaml.dump(value, defaultYamlDumpOptions)` of js-yaml,
/// with `seqNoIndent`, `noRefs`, `quoteStyle: "double"` and `sortKeys`, and the defaults of the
/// rest (an indent of 2, a line width of 80, block collections).
///
/// It covers what JSON holds: maps, lists, strings, numbers, booleans and null. A string is plain
/// when YAML reads it back as the same string, a literal or folded block when it has line breaks
/// or is too long for a line, and double-quoted otherwise, by the rules of js-yaml.
public enum KubeYAML {
  /// The YAML of `value`, ending with a line break.
  public static func dump(_ value: JSONValue) -> String {
    dump(ordered: KubeOrderedValue(value))
  }

  /// The YAML of `value` with the keys in the order of the value, as `yaml.dump` without `sortKeys`
  /// writes them, such as the YAML of an object in the editor.
  public static func dump(ordered value: KubeOrderedValue) -> String {
    var writer = Writer()
    let text = writer.node(
      value, level: 0, parent: nil, block: true, compact: true, isKey: false, isBlockSequence: false)
    return text + "\n" + (writer.openEnded ? "...\n" : "")
  }

  /// The YAML of a JSON text, or `nil` when the text is not JSON.
  public static func dump(json text: String) -> String? {
    guard let data = text.data(using: .utf8), let value = try? JSONValue.parse(data) else { return nil }
    return dump(value)
  }
}

/// A JSON value that keeps the order of the keys of its objects, which `JSONValue` loses.
public indirect enum KubeOrderedValue: Sendable, Equatable {
  case null
  case bool(Bool)
  case number(Double)
  case string(String)
  case array([KubeOrderedValue])
  case object([Member])

  public struct Member: Sendable, Equatable {
    public var key: String
    public var value: KubeOrderedValue

    public init(_ key: String, _ value: KubeOrderedValue) {
      self.key = key
      self.value = value
    }
  }

  /// The value with its keys sorted as `sortKeys: true` sorts them.
  public init(_ value: JSONValue) {
    switch value {
    case .null: self = .null
    case .bool(let flag): self = .bool(flag)
    case .number(let number): self = .number(number)
    case .string(let string): self = .string(string)
    case .array(let items): self = .array(items.map(KubeOrderedValue.init))
    case .object(let members):
      self = .object(
        members.keys.sorted(by: Self.precedes).map { Member($0, KubeOrderedValue(members[$0]!)) })
    }
  }

  /// The value with the keys of every object sorted.
  public var sortingKeys: KubeOrderedValue {
    switch self {
    case .array(let items): .array(items.map(\.sortingKeys))
    case .object(let members):
      .object(
        members.map { Member($0.key, $0.value.sortingKeys) }.sorted { Self.precedes($0.key, $1.key) })
    default: self
    }
  }

  /// JavaScript compares strings by their UTF-16 code units.
  private static func precedes(_ left: String, _ right: String) -> Bool {
    left.utf16.lexicographicallyPrecedes(right.utf16)
  }
}

private enum Parent {
  case mapping
  case sequence
}

private enum ScalarStyle {
  case plain
  case doubleQuoted
  case literal
  case folded
}

private struct Writer {
  static let indent = 2
  static let lineWidth = 80
  var openEnded = false

  mutating func node(
    _ value: KubeOrderedValue, level: Int, parent: Parent?, block: Bool, compact: Bool, isKey: Bool, isBlockSequence: Bool
  ) -> String {
    switch value {
    case .object(let members):
      openEnded = members.isEmpty ? false : openEnded
      guard block, !members.isEmpty else { return "{}" }
      return mapping(members, level: level, compact: compact)
    case .array(let items):
      openEnded = items.isEmpty ? false : openEnded
      guard block, !items.isEmpty else { return "[]" }
      return sequence(items, level: !isBlockSequence && level > 0 ? level - 1 : level, compact: compact)
    case .null:
      openEnded = false
      return "null"
    case .bool(let flag):
      openEnded = false
      return flag ? "true" : "false"
    case .number(let number):
      openEnded = false
      return JSNumber.yaml(number)
    case .string(let string):
      return scalar(string, level: level, parent: parent, isKey: isKey, flowOnly: !block)
    }
  }

  mutating func sequence(_ items: [KubeOrderedValue], level: Int, compact: Bool) -> String {
    var result = ""
    for item in items {
      let text = node(
        item, level: level + 1, parent: .sequence, block: true, compact: true, isKey: false, isBlockSequence: true)
      if !compact || !result.isEmpty { result += Self.nextLine(level) }
      result += text.isEmpty || text.hasPrefix("\n") ? "-" : "- "
      result += text
    }
    return result
  }

  mutating func mapping(_ members: [KubeOrderedValue.Member], level: Int, compact: Bool) -> String {
    var result = ""
    for member in members {
      let key = member.key
      var pair = ""
      if !compact || !result.isEmpty { pair += Self.nextLine(level) }
      let keyText = scalar(key, level: level + 1, parent: .mapping, isKey: true, flowOnly: false)
      let explicit = key.contains("\n") || keyText.unicodeScalars.count > 1024
      if explicit { pair += keyText.hasPrefix("\n") ? "?" : "? " }
      pair += keyText
      if explicit { pair += Self.nextLine(level) }
      let valueText = node(
        member.value, level: level + 1, parent: .mapping, block: true, compact: explicit, isKey: false,
        isBlockSequence: explicit)
      pair += valueText.isEmpty || valueText.hasPrefix("\n") ? ":" : ": "
      pair += valueText
      result += pair
    }
    return result
  }

  static func nextLine(_ level: Int) -> String {
    "\n" + String(repeating: " ", count: indent * level)
  }

  // MARK: Scalars

  mutating func scalar(_ value: String, level: Int, parent: Parent?, isKey: Bool, flowOnly: Bool) -> String {
    let shiftOfParent = level == 0 ? -1 : Self.indent * (level - 1)
    let shiftOfContent = Self.indent * max(1, level)
    let shiftOfFirstLine = isKey && !flowOnly ? Self.indent * (level - 1) : level == 0 ? 0 : Self.indent * level
    let plainAllowed = Self.canUsePlain(
      value, isKey: isKey, flowOnly: flowOnly, shiftOfFirstLine: shiftOfFirstLine, shiftOfContent: shiftOfContent)
    let blockAllowed = Self.canUseBlock(
      value, flowOnly: flowOnly, shiftOfParent: shiftOfParent, shiftOfContent: shiftOfContent)

    // The scalar style rules of js-yaml, in their order. A single-quoted style is never chosen with
    // `quoteStyle: "double"`.
    var style = ScalarStyle.plain
    if Patterns.invisible.matches(value) || Patterns.whitespaceOnly.matches(value) { style = .doubleQuoted }
    if style == .plain && !isKey {
      let multiline = value.contains("\n")
      if !blockAllowed {
        if multiline { style = .doubleQuoted }
      } else {
        let width = max(min(Self.lineWidth, 40), Self.lineWidth - shiftOfContent)
        let shouldFold = value.split(separator: "\n", omittingEmptySubsequences: false).contains { line in
          line.utf16.count > width && !line.hasPrefix(" ") && Patterns.foldPoint.matches(String(line))
        }
        if shouldFold {
          style = .folded
        } else if multiline {
          style = .literal
        }
      }
    }
    if parent == nil, style == .literal || style == .folded, Patterns.leadingSpace.matches(value) {
      style = .doubleQuoted
    }
    if style == .plain && !plainAllowed { style = .doubleQuoted }
    if (style == .literal || style == .folded) && !blockAllowed { style = .doubleQuoted }

    openEnded = (style == .literal || style == .folded) && (value == "\n" || value.hasSuffix("\n\n"))

    switch style {
    case .plain:
      return Self.flowBreaks(value, shiftOfContent: shiftOfContent)
    case .doubleQuoted:
      return "\"" + Self.escape(value) + "\""
    case .literal:
      return "|" + Self.blockHeader(value, shiftOfParent: shiftOfParent, shiftOfContent: shiftOfContent)
        + Self.droppingEndingNewline(Self.indented(value, by: shiftOfContent))
    case .folded:
      let width = max(min(Self.lineWidth, 40), Self.lineWidth - shiftOfContent)
      return ">" + Self.blockHeader(value, shiftOfParent: shiftOfParent, shiftOfContent: shiftOfContent)
        + Self.droppingEndingNewline(Self.indented(Self.folded(value, width: width), by: shiftOfContent))
    }
  }

  static func canUsePlain(_ value: String, isKey: Bool, flowOnly: Bool, shiftOfFirstLine: Int, shiftOfContent: Int)
    -> Bool
  {
    if !value.isEmpty {
      let pattern =
        isKey
        ? (flowOnly ? Patterns.plainFlowKey : Patterns.plainBlockKey)
        : (flowOnly ? Patterns.plainFlowIn : Patterns.plainFlowOut)
      if !pattern.matches(value) { return false }
      if shiftOfFirstLine == 0 && Patterns.forbiddenFirstLine.matches(value) { return false }
      if shiftOfContent == 0, let lineBreak = value.firstIndex(of: "\n"),
        Patterns.forbiddenContent.matches(String(value[value.index(after: lineBreak)...]))
      {
        return false
      }
    }
    return YAMLImplicitTypes.isString(value) && value != "="
  }

  static func canUseBlock(_ value: String, flowOnly: Bool, shiftOfParent: Int, shiftOfContent: Int) -> Bool {
    if flowOnly || !Patterns.blockContent.matches(value) { return false }
    let contentIndent = shiftOfContent - shiftOfParent
    if contentIndent < 1 { return false }
    if contentIndent > 9 && Patterns.leadingSpace.matches(value) { return false }
    if shiftOfContent == 0 && Patterns.forbiddenContent.matches(value) { return false }
    return true
  }

  static func flowBreaks(_ value: String, shiftOfContent: Int) -> String {
    guard value.contains("\n") else { return value }
    let pad = String(repeating: " ", count: shiftOfContent)
    var lines = value.split(separator: "\n", omittingEmptySubsequences: false)
    var result = String(lines.removeFirst())
    var breaks = 0
    for line in lines {
      breaks += 1
      if line.isEmpty && line.endIndex != value.endIndex { continue }
      result += String(repeating: "\n", count: breaks + 1) + pad + line
      breaks = 0
    }
    return result
  }

  static func indented(_ value: String, by spaces: Int) -> String {
    let indent = String(repeating: " ", count: spaces)
    var result = ""
    var line = ""
    for character in value {
      line.append(character)
      if character == "\n" {
        if line != "\n" { result += indent }
        result += line
        line = ""
      }
    }
    if !line.isEmpty { result += indent + line }
    return result
  }

  static func blockHeader(_ value: String, shiftOfParent: Int, shiftOfContent: Int) -> String {
    let indicator = Patterns.leadingSpace.matches(value) ? String(shiftOfContent - shiftOfParent) : ""
    let units = Array(value.utf16)
    let clip = units.last == 10
    let keep = clip && ((units.count >= 2 && units[units.count - 2] == 10) || value == "\n")
    return indicator + (keep ? "+" : clip ? "" : "-") + "\n"
  }

  static func droppingEndingNewline(_ value: String) -> String {
    value.hasSuffix("\n") ? String(value.dropLast()) : value
  }

  static func isMoreIndented(_ unit: UInt16?) -> Bool {
    unit == 32 || unit == 9
  }

  /// `foldLine`: breaks a line at spaces so that no part is longer than `width`, where it can.
  static func foldLine(_ line: [UInt16], width: Int) -> [UInt16] {
    if line.isEmpty || isMoreIndented(line.first) { return line }
    var result: [UInt16] = []
    var start = 0
    var current = 0
    // A break point is a space followed by a character other than a space or a tab.
    for next in line.indices where line[next] == 32 && next + 1 < line.count && !isMoreIndented(line[next + 1]) {
      if next - start > width {
        let end = current > start ? current : next
        result += [10] + line[start..<end]
        start = end + 1
      }
      current = next
    }
    result.append(10)
    if line.count - start > width && current > start {
      result += line[start..<current] + [10] + line[(current + 1)...]
    } else {
      result += line[start...]
    }
    return Array(result.dropFirst())
  }

  /// `foldBlockScalar`: the text of a folded block scalar, which reads back as `value`.
  static func folded(_ value: String, width: Int) -> String {
    let units = Array(value.utf16)
    let firstBreak = units.firstIndex(of: 10) ?? units.count
    var result = foldLine(Array(units[..<firstBreak]), width: width)
    var previousMoreIndented = units.first == 10 || isMoreIndented(units.first)
    var position = firstBreak
    while position < units.count {
      var breaks = 0
      while position < units.count && units[position] == 10 {
        breaks += 1
        position += 1
      }
      let lineEnd = units[position...].firstIndex(of: 10) ?? units.count
      let line = Array(units[position..<lineEnd])
      position = lineEnd
      let moreIndented = !line.isEmpty && isMoreIndented(line.first)
      result += [UInt16](repeating: 10, count: breaks)
      if !previousMoreIndented && !moreIndented && !line.isEmpty { result.append(10) }
      result += foldLine(line, width: width)
      previousMoreIndented = moreIndented
    }
    return String(decoding: result, as: UTF16.self)
  }

  /// `escapeString`: the text of a double-quoted scalar.
  static func escape(_ value: String) -> String {
    var result = ""
    for scalar in value.unicodeScalars {
      let code = scalar.value
      switch scalar {
      case "\0": result += "\\0"
      case "\u{07}": result += "\\a"
      case "\u{08}": result += "\\b"
      case "\t": result += "\\t"
      case "\n": result += "\\n"
      case "\u{0B}": result += "\\v"
      case "\u{0C}": result += "\\f"
      case "\r": result += "\\r"
      case "\u{1B}": result += "\\e"
      case "\"": result += "\\\""
      case "\\": result += "\\\\"
      case "\u{85}": result += "\\N"
      case "\u{A0}": result += "\\_"
      case "\u{2028}": result += "\\L"
      case "\u{2029}": result += "\\P"
      default:
        if code <= 0x1F || (0x7F...0xA0).contains(code) || code == 0xFEFF || code == 0xFFFE || code == 0xFFFF {
          let hex = String(code, radix: 16, uppercase: true)
          result +=
            code <= 0xFF
            ? "\\x" + String(repeating: "0", count: 2 - hex.count) + hex
            : "\\u" + String(repeating: "0", count: 4 - hex.count) + hex
        } else {
          result.unicodeScalars.append(scalar)
        }
      }
    }
    return result
  }
}

/// The regular expressions of the scalar styler of js-yaml, written for ICU.
private enum Patterns {
  struct Pattern: @unchecked Sendable {
    let regex: NSRegularExpression

    init(_ pattern: String, lines: Bool = false) {
      // The patterns are constants; one that does not compile is a programming error.
      regex = try! NSRegularExpression(pattern: pattern, options: lines ? [.anchorsMatchLines] : [])
    }

    func matches(_ value: String) -> Bool {
      regex.firstMatch(in: value, range: NSRange(value.startIndex..., in: value)) != nil
    }
  }

  static let printable = "[\\x09\\x0A\\x0D\\x20-\\x7E\\x85\\xA0-\\uD7FF\\uE000-\\uFFFD\\x{10000}-\\x{10FFFF}]"
  static let lineBreak = "[\\n\\r]"
  static let byteOrderMark = "\\uFEFF"
  static let white = "[ \\t]"
  static let nbChar = "(?:(?!(?:\(lineBreak)|\(byteOrderMark)))\(printable))"
  static let nsChar = "(?:(?!\(white))\(nbChar))"
  static let indicator = "[-?:,\\[\\]{}#&*!|>'\"%@`]"
  static let flowIndicator = "[,\\[\\]{}]"
  static let safeOut = nsChar
  static let safeIn = "(?:(?!\(flowIndicator))\(nsChar))"
  static let firstOut = "(?:(?:(?!\(indicator))\(nsChar))|[?:-](?=\(safeOut)))"
  static let firstIn = "(?:(?:(?!\(indicator))\(nsChar))|[?:-](?=\(safeIn)))"
  static let charOut = "(?:(?:(?![:#])\(safeOut))|:(?=\(safeOut)))#*"
  static let charIn = "(?:(?:(?![:#])\(safeIn))|:(?=\(safeIn)))#*"
  static let inLineOut = "(?:\(white)*\(charOut))*"
  static let inLineIn = "(?:\(white)*\(charIn))*"
  static let oneLineOut = "\(firstOut)#*\(inLineOut)"
  static let oneLineIn = "\(firstIn)#*\(inLineIn)"
  static let nextLineOut = "\\n+\(charOut)\(inLineOut)"
  static let nextLineIn = "\\n+\(charIn)\(inLineIn)"
  static let multiLineOut = "\(oneLineOut)(?:\(nextLineOut))*"
  static let multiLineIn = "\(oneLineIn)(?:\(nextLineIn))*"

  static let plainFlowOut = Pattern("^(?:\(multiLineOut))\\z")
  static let plainFlowIn = Pattern("^(?:\(multiLineIn))\\z")
  static let plainBlockKey = Pattern("^(?:\(oneLineOut))\\z")
  static let plainFlowKey = Pattern("^(?:\(oneLineIn))\\z")
  static let blockContent = Pattern("^(?:\(nbChar)|\\n)*\\z")
  static let forbiddenFirstLine = Pattern("^(?:---|\\.\\.\\.)(?=\\z|[ \\t\\n\\r])")
  static let forbiddenContent = Pattern("^(?:---|\\.\\.\\.)(?=$|[ \\t\\n\\r])", lines: true)
  static let invisible = Pattern("[\\t\\x7F-\\xA0\\u2028\\u2029\\uFEFF\\uFFFE\\uFFFF]")
  static let whitespaceOnly = Pattern("^\\s+\\z")
  static let leadingSpace = Pattern("^\\n* ")
  static let foldPoint = Pattern(" [^ \\t]")
}

/// The implicit types of the dump schema of js-yaml: a plain scalar that YAML would read as null, a
/// boolean, a number, a timestamp or a merge key has to be quoted to stay a string.
enum YAMLImplicitTypes {
  private typealias Pattern = Patterns.Pattern

  private static let nulls: Set<String> = ["", "~", "null", "Null", "NULL"]
  private static let booleans: Set<String> = [
    "true", "True", "TRUE", "y", "Y", "yes", "Yes", "YES", "on", "On", "ON",
    "false", "False", "FALSE", "n", "N", "no", "No", "NO", "off", "Off", "OFF",
  ]
  private static let intYAML11 = Pattern(
    "^(?:[-+]?0b[0-1_]+|[-+]?0[0-7_]+|[-+]?0x[0-9a-fA-F_]+|[-+]?[0-9][0-9_]*(?::[0-5]?[0-9])+|[-+]?(?:0|[1-9][0-9_]*))\\z"
  )
  private static let intCore = Pattern("^(?:0o[0-7]+|0x[0-9a-fA-F]+|[-+]?[0-9]+)\\z")
  private static let floatYAML11 = Pattern(
    "^(?:[-+]?(?:(?:[0-9][0-9_]*)?\\.[0-9_]*)(?:[eE][-+][0-9]+)?|[-+]?[0-9][0-9_]*(?::[0-5]?[0-9])+\\.[0-9_]*|[-+]?\\.(?:inf|Inf|INF)|\\.(?:nan|NaN|NAN))\\z"
  )
  private static let floatCore = Pattern(
    "^(?:[-+]?[0-9]+(?:\\.[0-9]*)?(?:[eE][-+]?[0-9]+)?|[-+]?\\.[0-9]+(?:[eE][-+]?[0-9]+)?|[-+]?\\.(?:inf|Inf|INF)|\\.(?:nan|NaN|NAN))\\z"
  )
  private static let floatSpecial = Pattern("^(?:[-+]?\\.(?:inf|Inf|INF)|\\.(?:nan|NaN|NAN))\\z")
  private static let date = Pattern("^([0-9][0-9][0-9][0-9])-([0-9][0-9])-([0-9][0-9])\\z")
  private static let timestamp = Pattern(
    "^([0-9][0-9][0-9][0-9])-([0-9][0-9]?)-([0-9][0-9]?)(?:[Tt]|[ \\t]+)([0-9][0-9]?):([0-9][0-9]):([0-9][0-9])(?:\\.([0-9]*))?(?:[ \\t]*(Z|([-+])([0-9][0-9]?)(?::([0-9][0-9]))?))?\\z"
  )

  /// Whether YAML reads `value`, written plain, as the string itself.
  static func isString(_ value: String) -> Bool {
    if nulls.contains(value) || booleans.contains(value) || value == "<<" { return false }
    if date.matches(value) || timestamp.matches(value) { return false }
    if intYAML11.matches(value) && integerYAML11(value).isFinite { return false }
    if intCore.matches(value) && integerCore(value).isFinite { return false }
    if floatYAML11.matches(value) && (floatYAML11Value(value).isFinite || floatSpecial.matches(value)) { return false }
    if floatCore.matches(value) && (floatCoreValue(value).isFinite || floatSpecial.matches(value)) { return false }
    return true
  }

  /// `parseInt` of the digits of `text` in `radix`, as JavaScript does it: a double, which is
  /// infinite for a number too large for one.
  private static func parseInt(_ text: Substring, radix: Double) -> Double {
    text.reduce(0) { result, character in result * radix + Double(character.hexDigitValue ?? 0) }
  }

  private static func signed(_ text: String) -> (sign: Double, rest: Substring) {
    if text.hasPrefix("-") { return (-1, text.dropFirst()) }
    if text.hasPrefix("+") { return (1, text.dropFirst()) }
    return (1, Substring(text))
  }

  private static func integerYAML11(_ text: String) -> Double {
    let (sign, value) = signed(text.replacingOccurrences(of: "_", with: ""))
    if value.hasPrefix("0b") { return sign * parseInt(value.dropFirst(2), radix: 2) }
    if value.hasPrefix("0x") { return sign * parseInt(value.dropFirst(2), radix: 16) }
    if value.contains(":") {
      return sign
        * value.split(separator: ":", omittingEmptySubsequences: false).reduce(0) { $0 * 60 + (Double($1) ?? 0) }
    }
    if value != "0" && value.hasPrefix("0") { return sign * parseInt(value, radix: 8) }
    return sign * parseInt(value, radix: 10)
  }

  private static func integerCore(_ text: String) -> Double {
    let (sign, value) = signed(text)
    if value.hasPrefix("0o") { return sign * parseInt(value.dropFirst(2), radix: 8) }
    if value.hasPrefix("0x") { return sign * parseInt(value.dropFirst(2), radix: 16) }
    return sign * parseInt(value, radix: 10)
  }

  private static func floatYAML11Value(_ text: String) -> Double {
    let (sign, value) = signed(text.lowercased().replacingOccurrences(of: "_", with: ""))
    if value.contains(":") {
      return sign
        * value.split(separator: ":", omittingEmptySubsequences: false).reduce(0) { $0 * 60 + (Double($1) ?? 0) }
    }
    return sign * (Double(String(value)) ?? .nan)
  }

  private static func floatCoreValue(_ text: String) -> Double {
    let (sign, value) = signed(text.lowercased())
    return sign * (Double(String(value)) ?? .nan)
  }
}

/// Numbers as JavaScript writes them (`Number.prototype.toString`), and as js-yaml represents them.
enum JSNumber {
  /// The YAML of a number: an integer as JavaScript writes it, a float with `.e` for an exponent
  /// that follows the digits directly, and `-0.0` for negative zero.
  static func yaml(_ number: Double) -> String {
    if number.isNaN { return ".nan" }
    if number == .infinity { return ".inf" }
    if number == -.infinity { return "-.inf" }
    if number == 0 && number.sign == .minus { return "-0.0" }
    let text = string(number)
    if let e = text.firstIndex(of: "e"), text[..<e].allSatisfy({ $0.isNumber || $0 == "-" || $0 == "+" }) {
      return text.replacingCharacters(in: e...e, with: ".e")
    }
    return text
  }

  /// `Number.prototype.toString()` of a finite number.
  static func string(_ number: Double) -> String {
    if number == 0 { return "0" }
    if number < 0 { return "-" + string(-number) }
    // Swift writes the shortest digits that read back as the same number, as JavaScript does; only
    // the layout differs.
    let description = "\(number)"
    var mantissa = description
    var exponent = 0
    if let e = description.firstIndex(where: { $0 == "e" || $0 == "E" }) {
      mantissa = String(description[..<e])
      exponent = Int(description[description.index(after: e)...]) ?? 0
    }
    let parts = mantissa.split(separator: ".", omittingEmptySubsequences: false)
    let integer = String(parts[0])
    let fraction = parts.count > 1 ? String(parts[1]) : ""
    var digits = integer + fraction
    var point = integer.count + exponent
    while digits.hasPrefix("0") {
      digits.removeFirst()
      point -= 1
    }
    while digits.hasSuffix("0") { digits.removeLast() }
    let count = digits.count
    if count <= point && point <= 21 {
      return digits + String(repeating: "0", count: point - count)
    }
    if 0 < point && point <= 21 {
      return String(digits.prefix(point)) + "." + String(digits.dropFirst(point))
    }
    if -6 < point && point <= 0 {
      return "0." + String(repeating: "0", count: -point) + digits
    }
    let power = point - 1
    let head = String(digits.prefix(1)) + (count > 1 ? "." + String(digits.dropFirst()) : "")
    return head + "e" + (power < 0 ? "-" : "+") + String(abs(power))
  }
}
