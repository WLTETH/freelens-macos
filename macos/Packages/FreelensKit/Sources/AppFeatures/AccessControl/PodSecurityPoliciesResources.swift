/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import DesignSystem
import Foundation
import KubeKit
import SidecarClient
import SwiftUI

/// The pod security policies of a cluster: the list at `/pod-security-policies` (`PodSecurityPolicies`) and
/// the details of a policy (`PodSecurityPolicyDetails`).
@MainActor
enum PodSecurityPoliciesResources {
  static let path = "/pod-security-policies"

  static var registrations: [ClusterResourceRegistration] {
    [.list(path, list)]
  }

  enum Column {
    static let name = "name"
    static let privileged = "privileged"
    static let volumes = "volumes"
    static let age = "age"
  }

  static var kind: ResourceKind<PodSecurityPolicy> {
    ResourceKind(
      PodSecurityPolicy.self, details: { policy, _ in AnyView(PodSecurityPolicyDetailsSection(policy: policy)) })
  }

  static var list: ResourceList<PodSecurityPolicy> {
    ResourceList(
      kind: kind, title: "Pod Security Policies", tableId: "access_pod_security_policies",
      searchFilters: [
        { $0.searchFields },
        { $0.volumes },
        { [$0.rules.fsGroup, $0.rules.runAsGroup, $0.rules.runAsUser, $0.rules.supplementalGroups, $0.rules.seLinux] },
      ], isConfigurable: true, columns: columns)
  }

  static func columns(_ context: ResourceContext) -> [ResourceColumn<PodSecurityPolicy>] {
    [
      .text(id: Column.name, title: "Name", minWidth: 120, idealWidth: 240) { $0.name },
      ResourceColumn(
        id: Column.privileged, title: "Privileged", minWidth: 70, idealWidth: 100,
        sortKey: { .number($0.isPrivileged ? 1 : 0) }
      ) { Text($0.isPrivileged ? "Yes" : "No") },
      ResourceColumn(
        id: Column.volumes, title: "Volumes", minWidth: 120, idealWidth: 280,
        sortKey: { .list($0.volumes.map { .text($0) }) }
      ) { ResourceCells.text($0.volumes.joined(separator: ", ")) },
      .age(id: Column.age),
    ]
  }
}

/// The rows of the details of a policy that need to read the parts of its spec that the model keeps as JSON.
enum PodSecurityPolicyLogic {
  static func array(_ value: JSONValue?) -> [JSONValue]? {
    guard case .array(let items)? = value else { return nil }
    return items
  }

  /// `allowedCSIDrivers.map(name)`.
  static func csiDrivers(_ spec: PodSecurityPolicySpec) -> String? {
    array(spec.allowedCSIDrivers).map { $0.map { $0["name"]?.stringValue ?? "" }.joined(separator: ", ") }
  }

  /// `allowedFlexVolumes.map(driver)`.
  static func flexVolumes(_ spec: PodSecurityPolicySpec) -> String? {
    array(spec.allowedFlexVolumes).map { $0.map { $0["driver"]?.stringValue ?? "" }.joined(separator: ", ") }
  }

  /// A host path of `allowedHostPaths`: the prefix and whether it is read only.
  static func hostPaths(_ spec: PodSecurityPolicySpec) -> [(prefix: String, readOnly: Bool)]? {
    array(spec.allowedHostPaths).map {
      $0.map { ($0["pathPrefix"]?.stringValue ?? "", $0["readOnly"] == .bool(true)) }
    }
  }

  /// `min - max` of a range, as its badge shows it.
  static func range(_ range: PodSecurityPolicySpec.Range) -> String { "\(range.min) - \(range.max)" }

  static func yesNo(_ value: Bool?) -> String { value == true ? "Yes" : "No" }

  static func names(_ value: JSONValue?) -> String? {
    array(value).map { $0.compactMap(\.stringValue).joined(separator: ", ") }
  }
}

private typealias Logic = PodSecurityPolicyLogic

struct PodSecurityPolicyDetailsSection: View {
  let policy: PodSecurityPolicy

  var body: some View {
    if let spec = policy.spec {
      content(spec)
    }
  }

  @ViewBuilder
  private func content(_ spec: PodSecurityPolicySpec) -> some View {
    if let capabilities = spec.allowedCapabilities {
      DetailRow("Allowed Capabilities", value: capabilities.joined(separator: ", "))
    }
    if let volumes = spec.volumes { DetailRow("Volumes", value: volumes.joined(separator: ", ")) }
    if let drivers = Logic.csiDrivers(spec) { DetailRow("Allowed CSI Drivers", value: drivers) }
    if let flex = Logic.flexVolumes(spec) { DetailRow("Allowed Flex Volumes", value: flex) }
    if let types = spec.allowedProcMountTypes {
      DetailRow("Allowed Proc Mount Types", value: types.joined(separator: ", "))
    }
    if let sysctls = spec.allowedUnsafeSysctls {
      DetailRow("Allowed Unsafe Sysctls", value: sysctls.joined(separator: ", "))
    }
    if let sysctls = spec.forbiddenSysctls { DetailRow("Forbidden Sysctls", value: sysctls.joined(separator: ", ")) }
    DetailRow("Allow Privilege Escalation", value: Logic.yesNo(spec.allowPrivilegeEscalation))
    DetailRow("Privileged", value: Logic.yesNo(spec.privileged))
    DetailRow("Read-only Root Filesystem", value: Logic.yesNo(spec.readOnlyRootFilesystem))
    if let capabilities = spec.defaultAddCapabilities {
      DetailRow("Default Add Capabilities", value: capabilities.joined(separator: ", "))
    }
    if let capabilities = spec.requiredDropCapabilities {
      DetailRow("Required Drop Capabilities", value: capabilities.joined(separator: ", "))
    }
    DetailRow("Host IPC", value: Logic.yesNo(spec.hostIPC))
    DetailRow("Host Network", value: Logic.yesNo(spec.hostNetwork))
    DetailRow("Host PID", value: Logic.yesNo(spec.hostPID))
    if let ports = spec.hostPorts { DetailLabelsRow("Host Ports (Min-Max)", labels: ports.map(Logic.range)) }

    if let paths = Logic.hostPaths(spec) {
      DetailSectionTitle("Allowed Host Paths")
      Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 6) {
        GridRow {
          Text("Path Prefix")
          Text("Read-only")
        }
        .foregroundStyle(.secondary)
        Divider()
        ForEach(Array(paths.enumerated()), id: \.offset) { _, path in
          GridRow {
            Text(path.prefix)
            Text(path.readOnly ? "Yes" : "No")
          }
          .textSelection(.enabled)
        }
      }
      .padding(.vertical, 4)
    }

    ruleGroup("Fs Group", spec.fsGroup)
    ruleGroup("Run As Group", spec.runAsGroup)
    ruleGroup("Run As User", spec.runAsUser)
    ruleGroup("Supplemental Groups", spec.supplementalGroups)

    if let runtime = spec.runtimeClass, runtime != .null {
      DetailSectionTitle("Runtime Class")
      DetailRow(
        "Allowed Runtime Class Names",
        value: Logic.names(runtime["allowedRuntimeClassNames"]).flatMap { $0.isEmpty ? nil : $0 } ?? "-")
      DetailRow(
        "Default Runtime Class Name",
        value: runtime["defaultRuntimeClassName"]?.stringValue.flatMap { $0.isEmpty ? nil : $0 } ?? "-")
    }

    if let linux = spec.seLinux, linux != .null {
      DetailSectionTitle("Se Linux")
      DetailRow("Rule", value: linux["rule"]?.stringValue)
      if let options = linux["seLinuxOptions"], options != .null {
        DetailRow("Level", value: options["level"]?.stringValue)
        DetailRow("Role", value: options["role"]?.stringValue)
        DetailRow("Type", value: options["type"]?.stringValue)
        DetailRow("User", value: options["user"]?.stringValue)
      }
    }
  }

  @ViewBuilder
  private func ruleGroup(_ title: String, _ group: PodSecurityPolicySpec.IDRule?) -> some View {
    if let group {
      DetailSectionTitle(title)
      DetailRow("Rule", value: group.rule)
      if let ranges = group.ranges {
        DetailLabelsRow("Ranges (Min-Max)", labels: ranges.map(PodSecurityPolicyLogic.range))
      }
    }
  }
}
