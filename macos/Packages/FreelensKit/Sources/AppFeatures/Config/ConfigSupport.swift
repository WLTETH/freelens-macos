/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import DesignSystem
import Foundation
import KubeKit
import SidecarClient
import SwiftUI

/// `base64` of `packages/utility-features/utilities`: UTF-8 text in base64, with the same checks.
enum ConfigBase64 {
  private static let pattern = try! NSRegularExpression(
    pattern: #"^(?:[A-Za-z0-9+/]{4})*(?:[A-Za-z0-9+/]{2}==|[A-Za-z0-9+/]{3}=|[A-Za-z0-9+/]{2,3})?$"#)

  /// The text of a base64 value, or `nil` when it is not base64 or its bytes are not UTF-8.
  static func decode(_ value: String) -> String? {
    let range = NSRange(value.startIndex..., in: value)
    guard pattern.firstMatch(in: value, range: range) != nil else { return nil }
    let padded = value + String(repeating: "=", count: (4 - value.count % 4) % 4)
    guard let data = Data(base64Encoded: padded) else { return nil }
    return String(data: data, encoding: .utf8)
  }

  static func encode(_ text: String) -> String {
    Data(text.utf8).base64EncodedString()
  }
}

/// `metricUnitsToNumber` of `packages/utility-features/utilities`.
enum ConfigMetricUnits {
  private static let suffixes = ["k", "m", "g", "t", "q"]

  static func number(_ value: String) -> Double? {
    let suffix = value.lowercased().suffix(1)
    let index = suffixes.firstIndex(of: String(suffix)) ?? -1
    guard let number = prefixNumber(value) else { return nil }
    return ((number * pow(1000, Double(index + 1)) * 10).rounded() / 10).rounded(.towardZero)
  }

  /// `parseFloat`: the longest numeric prefix.
  static func prefixNumber(_ text: String) -> Double? {
    var end = text.endIndex
    while end > text.startIndex {
      if let number = Double(text[text.startIndex..<end]) { return number }
      end = text.index(before: end)
    }
    return nil
  }
}

/// Text helpers of the details that the Electron app takes from JavaScript and lodash.
enum ConfigText {
  /// `startCase` of lodash: `maxAllowed` and `ephemeral-storage` become `Max Allowed` and
  /// `Ephemeral Storage`.
  static func startCase(_ text: String) -> String {
    var words: [String] = []
    var word = ""
    var previous: Character?
    for character in text {
      if !(character.isLetter || character.isNumber) {
        if !word.isEmpty { words.append(word) }
        word = ""
      } else {
        if let previous, character.isUppercase, previous.isLowercase || previous.isNumber {
          words.append(word)
          word = ""
        }
        word.append(character)
      }
      previous = character
    }
    if !word.isEmpty { words.append(word) }
    return words.map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: " ")
  }

  /// A number as JavaScript writes it: `80`, not `80.0`.
  static func number(_ value: Double) -> String {
    value.rounded() == value && abs(value) < 1e15 ? String(Int(value)) : String(value)
  }

  /// The label of a value that may be missing: `""` when it is.
  static func text(_ value: Int?) -> String { value.map(String.init) ?? "" }
}

/// What the details of the rules of an admission webhook or policy show.
enum ConfigRules {
  /// The lines of one rule, as the details list them: an empty API group is `core`.
  static func lines(_ rule: RuleWithOperations) -> [String] {
    var lines = [
      "API Groups: \((rule.apiGroups ?? []).map { $0.isEmpty ? "core" : $0 }.joined(separator: ", "))",
      "API Versions: \((rule.apiVersions ?? []).joined(separator: ", "))",
      "Operations: \((rule.operations ?? []).joined(separator: ", "))",
    ]
    if let resources = rule.resources { lines.append("Resources: \(resources.joined(separator: ", "))") }
    if let scope = rule.scope, !scope.isEmpty { lines.append("Scope: \(scope)") }
    return lines
  }

  /// The lines of one rule of the match constraints of a policy, which can also name resources.
  static func lines(_ rule: NamedRuleWithOperations) -> [String] {
    var lines = [
      "API Groups: \((rule.apiGroups ?? []).map { $0.isEmpty ? "core" : $0 }.joined(separator: ", "))",
      "API Versions: \((rule.apiVersions ?? []).joined(separator: ", "))",
      "Operations: \((rule.operations ?? []).joined(separator: ", "))",
    ]
    if let resources = rule.resources { lines.append("Resources: \(resources.joined(separator: ", "))") }
    if let names = rule.resourceNames { lines.append("Resource Names: \(names.joined(separator: ", "))") }
    if let scope = rule.scope, !scope.isEmpty { lines.append("Scope: \(scope)") }
    return lines
  }

  /// `AdmissionPolicySelectors`: `key=value` for each label, then each expression.
  static func requirements(_ selector: LabelSelector) -> [String] {
    JSKeyOrder.entries(selector.matchLabels ?? [:]).map { "\($0.key)=\($0.value)" }
      + (selector.matchExpressions ?? []).map(expression)
  }

  static func expression(_ expression: LabelMatchExpression) -> String {
    let values = (expression.values ?? []).joined(separator: ", ")
    return switch expression.operator {
    case "In": "\(expression.key) in (\(values))"
    case "NotIn": "\(expression.key) notin (\(values))"
    case "Exists": expression.key
    case "DoesNotExist": "!\(expression.key)"
    default: ""
    }
  }
}

/// A group of lines in a details row, one under the other, such as the rules of a webhook.
struct ConfigLines: View {
  let lines: [String]

  var body: some View {
    VStack(alignment: .leading, spacing: 2) {
      ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
        Text(line)
      }
    }
  }
}

/// A row with the rules of a webhook or policy. Each rule is a group of lines.
struct ConfigRulesRow: View {
  let name: String
  let rules: [[String]]

  var body: some View {
    DetailRow(name) {
      VStack(alignment: .leading, spacing: 6) {
        ForEach(Array(rules.enumerated()), id: \.offset) { _, lines in
          ConfigLines(lines: lines)
        }
      }
    }
  }
}

/// The text shown for a section with no entries, such as "No webhooks set".
struct ConfigEmptyNote: View {
  let text: String

  var body: some View {
    Text(text)
      .opacity(0.6)
      .padding(.vertical, 8)
      .frame(maxWidth: .infinity, alignment: .leading)
  }
}

/// A "Show" / "Hide" link that opens content below it, as `DrawerParamToggler`.
struct ConfigToggler<Content: View>: View {
  let name: String
  let label: String
  let content: Content
  @State private var isExpanded = false

  init(_ name: String, label: String, @ViewBuilder content: () -> Content) {
    self.name = name
    self.label = label
    self.content = content()
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 4) {
      DetailRow(name) {
        HStack(spacing: 8) {
          Text(label)
          Button {
            isExpanded.toggle()
          } label: {
            HStack(spacing: 2) {
              Text(isExpanded ? "Hide" : "Show")
              Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                .imageScale(.small)
            }
          }
          .buttonStyle(.link)
          .accessibilityLabel(name)
          .accessibilityValue(isExpanded ? "Shown" : "Hidden")
        }
      }
      if isExpanded {
        content
      }
    }
  }
}
