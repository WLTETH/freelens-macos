/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import DesignSystem
import Foundation
import KubeKit
import SidecarClient
import SwiftUI

// MARK: Horizontal pod autoscalers

/// The horizontal pod autoscalers of a cluster: the list at `/hpa` (`HorizontalPodAutoscalers`) and
/// the details of an autoscaler (`HorizontalPodAutoscalerDetails`).
@MainActor
enum HorizontalPodAutoscalersResources {
  static let path = "/hpa"

  static var registrations: [ClusterResourceRegistration] {
    [.list(path, list)]
  }

  enum Column {
    static let name = "name"
    static let namespace = "namespace"
    static let metrics = "metrics"
    static let minPods = "min-pods"
    static let maxPods = "max-pods"
    static let replicas = "replicas"
    static let age = "age"
    static let conditions = "conditions"
  }

  static var kind: ResourceKind<HorizontalPodAutoscaler> {
    ResourceKind(
      HorizontalPodAutoscaler.self,
      details: { hpa, context in AnyView(HorizontalPodAutoscalerDetailsSection(hpa: hpa, context: context)) })
  }

  static var list: ResourceList<HorizontalPodAutoscaler> {
    ResourceList(
      kind: kind, title: "Horizontal Pod Autoscalers", tableId: "configuration_hpa",
      searchFilters: [{ $0.searchFields }], isConfigurable: true, columns: columns)
  }

  static func columns(_ context: ResourceContext) -> [ResourceColumn<HorizontalPodAutoscaler>] {
    [
      .text(id: Column.name, title: "Name", minWidth: 120, idealWidth: 220) { $0.name },
      ResourceColumn(
        id: Column.namespace, title: "Namespace", minWidth: 80, idealWidth: 140, sortKey: { .text($0.namespace ?? "") }
      ) { ResourceCells.namespaceBadge($0.namespace ?? "", context: context) },
      ResourceColumn(id: Column.metrics, title: "Metrics", minWidth: 120, idealWidth: 220) {
        ResourceCells.text(HPAMetrics.target(of: $0))
      },
      ResourceColumn(
        id: Column.minPods, title: "Min Pods", minWidth: 60, idealWidth: 80, sortKey: { .number(Double($0.minPods)) }
      ) { Text(String($0.minPods)) },
      ResourceColumn(
        id: Column.maxPods, title: "Max Pods", minWidth: 60, idealWidth: 80, sortKey: { .number(Double($0.maxPods)) }
      ) { Text(String($0.maxPods)) },
      ResourceColumn(
        id: Column.replicas, title: "Replicas", minWidth: 60, idealWidth: 80, sortKey: { .number(Double($0.replicas)) }
      ) { Text(String($0.replicas)) },
      .age(id: Column.age),
      ResourceColumn(id: Column.conditions, title: "Conditions", minWidth: 120, idealWidth: 240) {
        ConfigConditionsList(conditions: $0.conditions)
      },
    ]
  }
}

/// The metrics of an autoscaler, as the list and the details show them: `get-metrics`, the two
/// metric parsers and `getMetricName` of the Electron app. The metrics are kept as sent, because
/// `autoscaling/v2` and `v2beta1` name their fields differently.
enum HPAMetrics {
  /// `getMetricName`.
  static func name(_ metric: HPAMetric?) -> String? {
    guard let metric else { return nil }
    switch metric.type {
    case "Resource": return metric.resource?["name"]?.stringValue
    case "Pods":
      return nonEmpty(metric.pods?["metricName"]?.stringValue) ?? metric.pods?["metric"]?["name"]?.stringValue
    case "Object":
      return nonEmpty(metric.object?["metricName"]?.stringValue) ?? metric.object?["metric"]?["name"]?.stringValue
    case "External":
      return nonEmpty(metric.external?["metricName"]?.stringValue)
        ?? metric.external?["metric"]?["name"]?.stringValue
    case "ContainerResource": return metric.containerResource?["name"]?.stringValue
    default: return nil
    }
  }

  private static func nonEmpty(_ value: String?) -> String? {
    value.flatMap { $0.isEmpty ? nil : $0 }
  }

  struct CurrentTarget: Equatable {
    var current: String?
    var target: String?

    /// The parser found a value, as the values of `getMetrics` use them: an empty text is none.
    var hasValue: Bool { !(current ?? "").isEmpty || !(target ?? "").isEmpty }
  }

  /// A number as the percent text, else the string value.
  private static func utilization(_ source: JSONValue?, _ utilization: String, _ value: String) -> String? {
    if case .number(let number)? = source?[utilization] { return "\(ConfigText.number(number))%" }
    return source?[value]?.stringValue
  }

  private static func first(_ source: JSONValue?, _ keys: String...) -> String? {
    for key in keys {
      if let value = source?[key]?.stringValue { return value }
    }
    return nil
  }

  /// `HorizontalPodAutoscalerV2MetricParser`.
  static func v2(_ type: String, current: JSONValue?, target: JSONValue?) -> CurrentTarget {
    switch type {
    case "Resource", "ContainerResource":
      return CurrentTarget(
        current: utilization(current?["current"], "averageUtilization", "averageValue"),
        target: utilization(target?["target"], "averageUtilization", "averageValue"))
    case "Pods":
      return CurrentTarget(
        current: current?["current"]?["averageValue"]?.stringValue,
        target: target?["target"]?["averageValue"]?.stringValue)
    case "Object":
      return CurrentTarget(
        current: first(current?["current"], "value", "averageValue"),
        target: first(target?["target"], "value", "averageValue"))
    case "External":
      func average(_ source: JSONValue?) -> String? {
        guard let value = source?["averageValue"]?.stringValue, !value.isEmpty else { return nil }
        return "\(value) (avg)"
      }
      return CurrentTarget(
        current: current?["current"]?["value"]?.stringValue ?? average(current?["current"]),
        target: target?["target"]?["value"]?.stringValue ?? average(target?["target"]))
    default: return CurrentTarget()
    }
  }

  /// `HorizontalPodAutoscalerV1MetricParser`.
  static func v1(_ type: String, current: JSONValue?, target: JSONValue?) -> CurrentTarget {
    switch type {
    case "Resource", "ContainerResource":
      return CurrentTarget(
        current: utilization(current, "currentAverageUtilization", "currentAverageValue"),
        target: utilization(target, "targetAverageUtilization", "targetAverageValue"))
    case "Pods":
      return CurrentTarget(
        current: current?["currentAverageValue"]?.stringValue, target: target?["targetAverageValue"]?.stringValue)
    case "Object":
      return CurrentTarget(
        current: first(current, "currentValue", "averageValue"), target: first(target, "targetValue", "averageValue"))
    case "External":
      return CurrentTarget(
        current: first(current, "currentValue", "currentAverageValue"),
        target: first(target, "targetValue", "targetAverageValue"))
    default: return CurrentTarget()
    }
  }

  private static func member(_ metric: HPAMetric?) -> JSONValue? {
    guard let metric else { return nil }
    return switch metric.type {
    case "Resource": metric.resource
    case "Pods": metric.pods
    case "Object": metric.object
    case "External": metric.external
    case "ContainerResource": metric.containerResource
    default: nil
    }
  }

  /// `getHorizontalPodAutoscalerMetrics`: `current / target` for each metric, in the order of the
  /// spec; or the CPU utilization of an `autoscaling/v1` autoscaler.
  static func values(of hpa: HorizontalPodAutoscaler) -> [String] {
    if let target = hpa.spec?.targetCPUUtilizationPercentage, target != 0 {
      let current = hpa.status?.currentCPUUtilizationPercentage.flatMap { $0 == 0 ? nil : "\($0)%" } ?? "unknown"
      return ["\(current) / \(target)%"]
    }
    return hpa.metrics.map { metric in
      let currentMetric = hpa.currentMetrics.first { $0.type == metric.type && name($0) == name(metric) }
      let current = member(currentMetric)
      let target = member(metric)
      let second = v2(metric.type, current: current, target: target)
      let values = second.hasValue ? second : v1(metric.type, current: currentMetric.flatMap(member), target: target)
      return "\(values.current ?? "unknown") / \(values.target ?? "unknown")"
    }
  }

  /// The Metrics column: the first metric and how many more there are, or `--`.
  static func target(of hpa: HorizontalPodAutoscaler) -> String {
    let metrics = hpa.metrics
    if metrics.isEmpty, (hpa.spec?.targetCPUUtilizationPercentage ?? 0) == 0 { return "--" }
    let remain = metrics.count > 1 ? "+\(metrics.count - 1) more..." : ""
    return "\(values(of: hpa).first ?? "") \(remain)"
  }

  /// One row of the Metrics table of the details.
  struct Row: Equatable {
    var name: String
    /// The object a metric of type `Object` describes, as `Kind/name`.
    var target: Target?
    var values: String

    struct Target: Equatable {
      var kind: String
      var name: String
      var apiVersion: String?
    }

    /// The text of the name, with ` on Kind/name` for an object.
    var title: String { target.map { "\(name) on \($0.kind)/\($0.name)" } ?? name }
  }

  /// `renderMetrics`: the name of each metric, and its current and target values.
  static func rows(of hpa: HorizontalPodAutoscaler) -> [Row] {
    let metrics = hpa.metrics
    return values(of: hpa).enumerated().map { index, values in
      let metric = index < metrics.count ? metrics[index] : nil
      let metricName = name(metric)
      switch metric?.type {
      case "ContainerResource", "Resource":
        let source = metric?.resource ?? metric?.containerResource
        return Row(name: "Resource \(source?["name"]?.stringValue ?? "") on Pods", values: values)
      case "Pods":
        return Row(name: "\(metricName ?? "") on Pods", values: values)
      case "Object":
        let described = metric?.object?["describedObject"]
        let target = described?["name"]?.stringValue.map {
          Row.Target(
            kind: described?["kind"]?.stringValue ?? "", name: $0, apiVersion: described?["apiVersion"]?.stringValue)
        }
        return Row(name: metricName ?? "", target: target, values: values)
      case "External":
        let selector = metric?.external?["metricSelector"] ?? metric?.external?["metric"]?["selector"]
        return Row(name: "\(metricName ?? "") on \(selector.map(json) ?? "undefined")", values: values)
      default:
        return Row(
          name: (hpa.spec?.targetCPUUtilizationPercentage ?? 0) != 0 ? "CPU Utilization percentage" : "unknown",
          values: values)
      }
    }
  }

  /// `JSON.stringify` of a value.
  static func json(_ value: JSONValue) -> String {
    (try? value.serialized()).flatMap { String(data: $0, encoding: .utf8) } ?? ""
  }
}

struct HorizontalPodAutoscalerDetailsSection: View {
  let hpa: HorizontalPodAutoscaler
  let context: ResourceContext

  var body: some View {
    let reference = hpa.spec?.scaleTargetRef
    DetailRow("Reference") {
      if let reference {
        ResourceCells.link(
          "\(reference.kind)/\(reference.name)",
          to: context.link(
            kind: reference.kind, apiVersion: reference.apiVersion, name: reference.name, parentNamespace: hpa.namespace
          ),
          context: context)
      }
    }
    DetailRow("Min Pods", value: String(hpa.minPods))
    DetailRow("Max Pods", value: String(hpa.maxPods))
    DetailRow("Replicas", value: String(hpa.replicas))
    ConfigConditionsRow(conditions: hpa.conditions)
    if !hpa.metrics.isEmpty || (hpa.spec?.targetCPUUtilizationPercentage ?? 0) != 0 {
      DetailSectionTitle("Metrics")
      Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 6) {
        GridRow {
          Text("Name")
          Text("Current / Target")
        }
        .foregroundStyle(.secondary)
        Divider()
        ForEach(Array(HPAMetrics.rows(of: hpa).enumerated()), id: \.offset) { _, row in
          GridRow(alignment: .top) {
            HStack(spacing: 4) {
              Text(row.target == nil ? row.title : row.name)
              if let target = row.target {
                Text("on")
                ResourceCells.link(
                  "\(target.kind)/\(target.name)",
                  to: context.link(
                    kind: target.kind, apiVersion: target.apiVersion, name: target.name, parentNamespace: hpa.namespace),
                  context: context)
              }
            }
            Text(row.values)
          }
        }
      }
      .textSelection(.enabled)
      .padding(.vertical, 4)
    }
  }
}

// MARK: Vertical pod autoscalers

/// The vertical pod autoscalers of a cluster: the list at `/vpa` (`VerticalPodAutoscalers`) and the
/// details of an autoscaler (`VpaDetails`).
@MainActor
enum VerticalPodAutoscalersResources {
  static let path = "/vpa"

  static var registrations: [ClusterResourceRegistration] {
    [.list(path, list)]
  }

  enum Column {
    static let name = "name"
    static let namespace = "namespace"
    static let mode = "mode"
    static let age = "age"
    static let conditions = "conditions"
  }

  static var kind: ResourceKind<VerticalPodAutoscaler> {
    ResourceKind(
      VerticalPodAutoscaler.self,
      details: { vpa, context in AnyView(VerticalPodAutoscalerDetailsSection(vpa: vpa, context: context)) })
  }

  static var list: ResourceList<VerticalPodAutoscaler> {
    ResourceList(
      kind: kind, title: "Vertical Pod Autoscalers", tableId: "configuration_vpa",
      searchFilters: [{ $0.searchFields }], isConfigurable: true, columns: columns)
  }

  static func columns(_ context: ResourceContext) -> [ResourceColumn<VerticalPodAutoscaler>] {
    [
      .text(id: Column.name, title: "Name", minWidth: 120, idealWidth: 220) { $0.name },
      ResourceColumn(
        id: Column.namespace, title: "Namespace", minWidth: 80, idealWidth: 140, sortKey: { .text($0.namespace ?? "") }
      ) { ResourceCells.namespaceBadge($0.namespace ?? "", context: context) },
      ResourceColumn(id: Column.mode, title: "Mode", minWidth: 60, idealWidth: 100) { Text($0.mode) },
      .age(id: Column.age),
      ResourceColumn(id: Column.conditions, title: "Conditions", minWidth: 120, idealWidth: 240) {
        ConfigConditionsList(conditions: $0.conditions)
      },
    ]
  }
}

/// The rows of a resource map of the VPA details: `Cpu`, `Memory` and so on, each with its value.
struct VPAResourceRows: Equatable {
  var title: String
  var rows: [(name: String, value: String)]

  static func == (left: VPAResourceRows, right: VPAResourceRows) -> Bool {
    left.title == right.title && left.rows.elementsEqual(right.rows) { $0 == $1 }
  }

  init(_ title: String, _ values: [String: String]) {
    self.title = title
    rows = JSKeyOrder.entries(values).map { (ConfigText.startCase($0.key), $0.value) }
  }
}

/// What the VPA details show, as lines of data that the view lays out.
enum VPADetails {
  struct Recommendation: Equatable {
    var title: String
    var resources: [VPAResourceRows]
  }

  struct ContainerPolicy: Equatable {
    var title: String
    var mode: String
    var resources: [VPAResourceRows]
    var controlledResources: String
    var controlledValues: String
  }

  /// "Container Recommendation for web", with the target and the bounds that exist.
  static func recommendations(of vpa: VerticalPodAutoscaler) -> [Recommendation] {
    (vpa.status?.recommendation?.containerRecommendations ?? []).map { item in
      var resources = [VPAResourceRows("target", item.target ?? [:])]
      if let lower = item.lowerBound { resources.append(VPAResourceRows("lowerBound", lower)) }
      if let upper = item.upperBound { resources.append(VPAResourceRows("upperBound", upper)) }
      if let uncapped = item.uncappedTarget { resources.append(VPAResourceRows("uncappedTarget", uncapped)) }
      return Recommendation(
        title: "Container Recommendation for \(item.containerName ?? "<unknown>")", resources: resources)
    }
  }

  static func policies(of vpa: VerticalPodAutoscaler) -> [ContainerPolicy] {
    (vpa.spec?.resourcePolicy?.containerPolicies ?? []).map { policy in
      var resources: [VPAResourceRows] = []
      if let minimum = policy.minAllowed { resources.append(VPAResourceRows("minAllowed", minimum)) }
      if let maximum = policy.maxAllowed { resources.append(VPAResourceRows("maxAllowed", maximum)) }
      let controlled = policy.controlledResources ?? []
      return ContainerPolicy(
        title: "Container Policy for \(policy.containerName ?? "<unknown>")", mode: policy.mode ?? "Auto",
        resources: resources,
        controlledResources: controlled.isEmpty ? "cpu, memory" : controlled.joined(separator: ", "),
        controlledValues: policy.controlledValues ?? "RequestsAndLimits")
    }
  }

  /// The recommender of the spec: the first one, or `default`.
  static func recommender(of vpa: VerticalPodAutoscaler) -> String {
    vpa.spec?.recommenders?.first?["name"] ?? "default"
  }
}

struct VerticalPodAutoscalerDetailsSection: View {
  let vpa: VerticalPodAutoscaler
  let context: ResourceContext

  var body: some View {
    let target = vpa.spec?.targetRef
    DetailRow("Reference") {
      if let target {
        ResourceCells.link(
          "\(target.kind)/\(target.name)",
          to: context.link(
            kind: target.kind, apiVersion: target.apiVersion, name: target.name, parentNamespace: vpa.namespace),
          context: context)
      }
    }
    DetailRow("Recommender", value: VPADetails.recommender(of: vpa))
    if vpa.status != nil {
      DetailSectionTitle("Status")
      DetailRow("Status") {
        FlowLayout(spacing: 4) {
          ForEach(Array(vpa.readyConditions.enumerated()), id: \.offset) { _, condition in
            ConfigConditionBadge(
              label: condition.type, tooltip: condition.tooltip, tone: condition.isReady ? .ok : nil)
          }
        }
      }
      ForEach(Array(VPADetails.recommendations(of: vpa).enumerated()), id: \.offset) { _, item in
        DetailSectionTitle(item.title)
        resourceRows(item.resources)
      }
    }
    if let policy = vpa.spec?.updatePolicy {
      DetailSectionTitle("Update Policy")
      DetailRow("updateMode", value: policy.updateMode ?? "Auto")
      DetailRow("minReplicas", value: policy.minReplicas.map(String.init))
    }
    if vpa.spec?.resourcePolicy != nil {
      ForEach(Array(VPADetails.policies(of: vpa).enumerated()), id: \.offset) { _, policy in
        DetailSectionTitle(policy.title)
        DetailRow("mode", value: policy.mode)
        resourceRows(policy.resources)
        DetailRow("controlledResources", value: policy.controlledResources)
        DetailRow("controlledValues", value: policy.controlledValues)
      }
    }
    DetailSectionTitle("CRD details")
  }

  @ViewBuilder
  private func resourceRows(_ groups: [VPAResourceRows]) -> some View {
    ForEach(Array(groups.enumerated()), id: \.offset) { _, group in
      DetailRow(group.title) {
        VStack(alignment: .leading, spacing: 4) {
          ForEach(Array(group.rows.enumerated()), id: \.offset) { _, row in
            HStack {
              Text(row.name).foregroundStyle(.secondary)
              Text(row.value)
            }
          }
        }
      }
    }
  }
}
