/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import DesignSystem
import Foundation
import KubeKit
import SwiftUI

/// The conditions of an object in a list and in its details (`KubeObjectConditionsList` and
/// `KubeObjectConditionsDrawer`).
enum ConfigConditions {
  /// Higher priority comes first when the times are the same.
  static let priorities: [String: Int] = [
    "PodScheduled": 1, "PodReadyToStartContainers": 2, "ContainersReady": 3, "ArtifactInStorage": 3, "Released": 3,
    "Initialized": 4, "Ready": 5, "Synced": 6,
  ]

  /// `sortConditions`: the newer first, and with the same time the higher priority first. The order
  /// of the input decides between conditions that are equal.
  static func sorted(_ conditions: [KubeCondition]) -> [KubeCondition] {
    conditions.enumerated().sorted { left, right in
      let leftTime = ResourceDates.unixSeconds(left.element.lastTransitionTime)
      let rightTime = ResourceDates.unixSeconds(right.element.lastTransitionTime)
      if leftTime != rightTime { return leftTime > rightTime }
      let leftPriority = priorities[left.element.type] ?? 0
      let rightPriority = priorities[right.element.type] ?? 0
      if leftPriority != rightPriority { return leftPriority > rightPriority }
      return left.offset < right.offset
    }.map(\.element)
  }

  /// What a list shows: the conditions that are true, and `Ready` whatever its status, with `Ready`
  /// first. A condition that is not true is named `Not<type>`.
  static func listItems(_ conditions: [KubeCondition]) -> [ListItem] {
    let kept = sorted(conditions).filter { $0.status == "True" || $0.type == "Ready" }
    let ordered = kept.enumerated().sorted { left, right in
      let leftReady = left.element.type == "Ready"
      let rightReady = right.element.type == "Ready"
      if leftReady != rightReady { return leftReady }
      return left.offset < right.offset
    }.map(\.element)
    return ordered.map { condition in
      ListItem(
        type: condition.type, name: isNotTrue(condition) ? "Not\(condition.type)" : condition.type,
        tone: tone(of: condition), condition: condition)
    }
  }

  struct ListItem: Equatable {
    var type: String
    var name: String
    var tone: StatusTone?
    var condition: KubeCondition
  }

  static func isNotTrue(_ condition: KubeCondition) -> Bool {
    condition.status == "False" || condition.status == "Unknown"
  }

  /// The color of a condition: `error` for one that is not true, and the colors the autoscaler
  /// lists give to their own types.
  static func tone(of condition: KubeCondition) -> StatusTone? {
    if isNotTrue(condition) { return .error }
    return switch condition.type {
    case "AbleToScale": .ok
    case "ScalingActive": .info
    case "ScalingLimited": .softError
    default: nil
    }
  }

  /// `getTooltip`: each field with a value, by the name of the field, as `Name: value`. A time shows
  /// as "5m ago (date)".
  @MainActor
  static func tooltip(_ condition: KubeCondition, now: Date = Date()) -> String {
    let fields: [(String, String?)] = [
      ("lastHeartbeatTime", condition.lastHeartbeatTime), ("lastProbeTime", condition.lastProbeTime),
      ("lastTransitionTime", condition.lastTransitionTime), ("message", condition.message),
      ("reason", condition.reason), ("status", condition.status), ("type", condition.type),
    ]
    return fields.compactMap { key, value -> String? in
      guard let value else { return nil }
      let shown = isIso8601(value) ? ResourceTimestampText.text(value, now: now) : value
      return "\(key.prefix(1).uppercased() + key.dropFirst()): \(shown)"
    }.joined(separator: "\n")
  }

  private static func isIso8601(_ value: String) -> Bool {
    value.range(
      of: #"^\d{4}-\d{2}-\d{2}(T\d{2}:\d{2}(:\d{2}(\.\d+)?)?(Z|[+-]\d{2}:?\d{2})?)?$"#, options: .regularExpression)
      != nil
  }
}

/// The conditions in the column of a list.
struct ConfigConditionsList: View {
  let conditions: [KubeCondition]

  var body: some View {
    HStack(spacing: 8) {
      ForEach(Array(ConfigConditions.listItems(conditions).enumerated()), id: \.offset) { _, item in
        Text(item.name)
          .foregroundStyle(item.tone.map { AnyShapeStyle($0.text) } ?? AnyShapeStyle(.primary))
          .lineLimit(1)
          .help(ConfigConditions.tooltip(item.condition))
      }
    }
  }
}

/// The conditions of an object in its details, a badge for each.
struct ConfigConditionsRow: View {
  let conditions: [KubeCondition]

  var body: some View {
    if !conditions.isEmpty {
      DetailRow("Conditions") {
        FlowLayout(spacing: 4) {
          ForEach(Array(ConfigConditions.sorted(conditions).enumerated()), id: \.offset) { _, condition in
            ConfigConditionBadge(
              label: condition.type, tooltip: ConfigConditions.tooltip(condition),
              tone: ConfigConditions.isNotTrue(condition) ? .error : ConfigConditions.tone(of: condition),
              isDisabled: condition.status == "False")
          }
        }
      }
    }
  }
}

/// A badge with a tooltip of its own, for the conditions and statuses of the details.
struct ConfigConditionBadge: View {
  let label: String
  let tooltip: String
  var tone: StatusTone?
  var isDisabled = false

  var body: some View {
    Text(label)
      .foregroundStyle(tone.map { AnyShapeStyle($0.text) } ?? AnyShapeStyle(.primary))
      .padding(.horizontal, 5)
      .padding(.vertical, 2)
      .background(StatusTone.vague.fill, in: RoundedRectangle(cornerRadius: 4, style: .continuous))
      .opacity(isDisabled ? 0.5 : 1)
      .help(tooltip)
      .accessibilityElement(children: .ignore)
      .accessibilityLabel(label)
      .accessibilityHint(tooltip)
  }
}
