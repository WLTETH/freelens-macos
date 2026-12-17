/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation
import KubeKit

/// What the node list works out from the labels and the status of a node, and from its pods
/// (`route.tsx` of the nodes in the Electron app).
enum NodeLogic {
  // MARK: Labels

  static func instanceType(_ node: Node) -> String {
    let labels = node.metadata.labels ?? [:]
    return labels["node.kubernetes.io/instance-type"] ?? labels["beta.kubernetes.io/instance-type"] ?? ""
  }

  /// The node group, from the label of the first provider that has one.
  static func nodeGroup(_ node: Node) -> String {
    let labels = node.metadata.labels ?? [:]
    let keys = [
      "eks.amazonaws.com/nodegroup", "karpenter.sh/nodepool", "karpenter.k8s.aws/ec2nodeclass",
      "cloud.google.com/gke-nodepool", "kubernetes.azure.com/agentpool", "kops.k8s.io/instancegroup", "agentpool",
    ]
    return keys.lazy.compactMap { labels[$0] }.first ?? ""
  }

  /// `spot`, `on-demand` and the like, normalized from the labels of the providers.
  static func capacityType(_ node: Node) -> String {
    let labels = node.metadata.labels ?? [:]
    // Already normalized: "spot" | "on-demand".
    if let karpenter = labels["karpenter.sh/capacity-type"], !karpenter.isEmpty { return karpenter }
    // EKS: "SPOT" | "ON_DEMAND".
    if let eks = labels["eks.amazonaws.com/capacityType"], !eks.isEmpty {
      return eks.lowercased().replacingOccurrences(of: "_", with: "-")
    }
    // GKE: "spot" | "standard".
    if let gke = labels["cloud.google.com/gke-provisioning"], !gke.isEmpty {
      return gke == "standard" ? "on-demand" : gke
    }
    // GKE spot VMs and the legacy preemptible VMs.
    if labels["cloud.google.com/gke-spot"] == "true" { return "spot" }
    if labels["cloud.google.com/gke-preemptible"] == "true" { return "preemptible" }
    // AKS: "Spot" | "Regular".
    if let priority = labels["kubernetes.azure.com/scalesetpriority"], !priority.isEmpty {
      let lowered = priority.lowercased()
      return lowered == "regular" ? "on-demand" : lowered
    }
    return (labels["capacity-type"] ?? "").lowercased().replacingOccurrences(of: "_", with: "-")
  }

  // MARK: Numbers

  /// `formatCores`: two decimals below 10 cores, else one.
  static func formatCores(_ cores: Double) -> String {
    if cores.isNaN { return "N/A" }
    return cores < 10 ? String(format: "%.2f", cores) : String(format: "%.1f", cores)
  }

  private static let units = ["B", "KiB", "MiB", "GiB", "TiB", "PiB", "EiB"]

  /// `bytesToUnits`: `N/A` for a value that is not a positive number.
  static func bytesToUnits(_ bytes: Double, precision: Int = 1) -> String {
    if bytes <= 0 || bytes.isNaN || !bytes.isFinite { return "N/A" }
    let index = Int((log(bytes) / log(1024)).rounded(.down))
    // An index outside the units takes the last one, as the TypeScript does.
    let unit = index >= 0 && index < units.count ? index : units.count - 1
    return String(format: "%.\(precision)f%@", bytes / pow(1024, Double(unit)), units[unit])
  }

  /// `bytesToUnitsAligned`: `KiB` becomes `Ki`, and a value below 1 KiB shows in `Ki`.
  static func bytesAligned(_ bytes: Double) -> String {
    if bytes < 1024 { return String(format: "%.1fKi", bytes / 1024) }
    let text = bytesToUnits(bytes, precision: 1)
    return text.hasSuffix("B") ? String(text.dropLast()) : text
  }

  /// `toFixed(0)` of a percentage.
  static func percent(_ value: Double, _ capacity: Double, decimals: Int) -> String {
    String(format: "%.\(decimals)f", value * 100 / capacity)
  }

  // MARK: Pods

  /// The pods of a node that have not ended.
  static func nonTerminated(_ pods: [Pod], on node: Node) -> [Pod] {
    pods.filter { $0.nodeName == node.name && $0.statusPhase != "Succeeded" && $0.statusPhase != "Failed" }
  }

  /// `parseInt` of the pods the node can run, 0 without one.
  static func podCapacity(_ node: Node) -> Int {
    guard let text = node.status?.allocatable?["pods"] ?? node.status?.capacity?["pods"], !text.isEmpty else {
      return 0
    }
    return Int(text.prefix { $0.isASCII && $0.isNumber }) ?? 0
  }

  /// The CPU in cores and the memory in bytes the containers of `pods` request.
  static func requests(of pods: [Pod]) -> (cpu: Double, memory: Double) {
    var cpu = 0.0
    var memory = 0.0
    for pod in pods {
      for container in pod.containers {
        let requests = container.resources?.requests
        cpu += KubeQuantity.cpuCores(requests?["cpu"] ?? "") ?? 0
        let bytes = KubeQuantity.bytes(requests?["memory"] ?? "") ?? 0
        memory += bytes.isNaN ? 0 : bytes
      }
    }
    return (cpu, memory)
  }

  // MARK: Usage

  /// What a usage cell shows: a bar, a text, and the lines of its tooltip. A cell with neither bar nor
  /// text reads `N/A`.
  struct Usage: Equatable {
    struct Bar: Equatable {
      var max: Double
      var value: Double
      var secondary: Double?

      /// `valuePercent` of `LineProgress`: at most 100.
      static func fraction(_ value: Double, max: Double) -> Double {
        let ratio = value / max
        return ratio.isNaN ? 0 : Swift.min(1, Swift.max(0, ratio))
      }
    }

    var bar: Bar?
    var text: String?
    var tooltip: [String] = []

    /// `renderUsage`.
    static func make(
      usage: Double?, capacity: Double?, requests: Double?, text: String?, tooltip: [String] = []
    ) -> Usage {
      let hasUsage = usage.map { $0.isFinite } ?? false
      let hasRequests = (requests ?? 0) > 0
      let hasBar = (capacity ?? 0) != 0 && !(capacity?.isNaN ?? true) && (hasUsage || hasRequests)
      let shownText = text.flatMap { $0.isEmpty ? nil : $0 }
      guard hasBar || shownText != nil else { return Usage(bar: nil, text: nil) }
      let bar = hasBar ? Bar(max: capacity ?? 0, value: hasUsage ? usage ?? 0 : 0, secondary: hasRequests ? requests : nil) : nil
      return Usage(bar: bar, text: shownText, tooltip: tooltip)
    }
  }

  /// The CPU cell (`renderCpuUsage`).
  static func cpuUsage(
    node: Node, kubeUsage: Double, requests: Double, prometheus: (usage: Double?, capacity: Double?),
    podsLoaded: Bool
  ) -> Usage {
    let allocatable = node.status?.allocatable?["cpu"].flatMap(KubeQuantity.cpuCores) ?? 0
    // Prometheus gives the bar when it has the capacity; else the metrics server usage against what the node
    // allocates.
    let promCapacity = prometheus.capacity ?? 0
    let usage = (promCapacity != 0 ? prometheus.usage : kubeUsage) ?? .nan
    let capacity = promCapacity != 0 ? promCapacity : allocatable
    let textUsage = kubeUsage.isFinite ? kubeUsage : usage

    var lines: [String] = []
    if usage.isFinite && capacity != 0 {
      lines.append("CPU: \(percent(usage, capacity, decimals: 2))%, cores: \(formatCores(capacity))")
    }
    lines.append("Usage: \(formatCores(textUsage)) cores")
    if podsLoaded {
      var line = "Requests: \(formatCores(requests)) cores"
      if allocatable != 0 {
        line += " (\(percent(requests, allocatable, decimals: 0))% of allocatable \(formatCores(allocatable)))"
      }
      lines.append(line)
    }
    return Usage.make(
      usage: usage, capacity: capacity, requests: podsLoaded ? requests : nil,
      text: podsLoaded ? "\(formatCores(textUsage)) / \(formatCores(requests))" : formatCores(textUsage),
      tooltip: lines)
  }

  /// The memory cell (`renderMemoryUsage`).
  static func memoryUsage(
    node: Node, kubeUsage: Double, requests: Double, prometheus: (usage: Double?, capacity: Double?),
    podsLoaded: Bool
  ) -> Usage {
    let allocatable = node.status?.allocatable?["memory"].flatMap(KubeQuantity.bytes).flatMap { $0.isNaN ? nil : $0 } ?? 0
    let promCapacity = prometheus.capacity ?? 0
    let usage = (promCapacity != 0 ? prometheus.usage : kubeUsage) ?? .nan
    let capacity = promCapacity != 0 ? promCapacity : allocatable
    let textUsage = kubeUsage.isFinite ? kubeUsage : usage

    var lines: [String] = []
    if usage.isFinite && capacity != 0 {
      lines.append("Memory: \(percent(usage, capacity, decimals: 2))%, \(bytesToUnits(usage, precision: 3))")
    }
    lines.append("Usage: \(bytesToUnits(textUsage, precision: 3))")
    if podsLoaded {
      var line = "Requests: \(bytesToUnits(requests, precision: 3))"
      if allocatable != 0 {
        line +=
          " (\(percent(requests, allocatable, decimals: 0))% of allocatable \(bytesToUnits(allocatable, precision: 3)))"
      }
      lines.append(line)
    }
    return Usage.make(
      usage: usage, capacity: capacity, requests: podsLoaded ? requests : nil,
      text: podsLoaded ? "\(bytesAligned(textUsage)) / \(bytesAligned(requests))" : bytesAligned(textUsage),
      tooltip: lines)
  }

  /// The disk cell (`renderDiskUsage`), from Prometheus only.
  static func diskUsage(prometheus: (usage: Double?, capacity: Double?)) -> Usage {
    let usage = prometheus.usage
    let capacity = prometheus.capacity
    let hasMetrics = (usage?.isFinite ?? false) && (capacity ?? 0) != 0
    let text = hasMetrics ? "\(bytesAligned(usage ?? 0)) / \(bytesAligned(capacity ?? 0))" : nil
    let lines =
      hasMetrics
      ? [
        "Disk: \(percent(usage ?? 0, capacity ?? 1, decimals: 2))%, \(bytesToUnits(usage ?? 0, precision: 3))",
        "Size: \(bytesToUnits(capacity ?? 0, precision: 3))",
      ] : []
    return Usage.make(usage: usage, capacity: capacity, requests: nil, text: text, tooltip: lines)
  }

  /// What the pods cell shows (`renderPodsUsage`), `nil` for `N/A`.
  struct PodsUsage: Equatable {
    var count: Int
    var capacity: Int

    var text: String { capacity == 0 ? String(count) : "\(count) / \(capacity)" }
    var tooltip: String? {
      capacity == 0 ? nil : "Pods: \(count) of \(capacity) allocatable (\(Self.percent(count, capacity))%)"
    }

    private static func percent(_ count: Int, _ capacity: Int) -> String {
      String(format: "%.0f", Double(count) * 100 / Double(capacity))
    }
  }

  static func podsUsage(node: Node, pods: [Pod], podsLoaded: Bool) -> PodsUsage? {
    guard podsLoaded else { return nil }
    return PodsUsage(count: nonTerminated(pods, on: node).count, capacity: podCapacity(node))
  }
}
