/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import DesignSystem
import Foundation
import KubeKit
import SwiftUI

/// The network policies list at `/network-policies` and the details of a policy (`NetworkPolicies`
/// and `NetworkPolicyDetails` of the Electron app).
@MainActor
enum NetworkPoliciesResources {
  static let path = "/network-policies"

  static var registrations: [ClusterResourceRegistration] { [.list(path, list)] }

  enum Column {
    static let name = "name"
    static let namespace = "namespace"
    static let types = "types"
    static let age = "age"
  }

  static var kind: ResourceKind<NetworkPolicy> {
    ResourceKind(
      NetworkPolicy.self, details: { policy, _ in AnyView(NetworkPolicyDetailsSection(policy: policy)) })
  }

  static var list: ResourceList<NetworkPolicy> {
    ResourceList(
      kind: kind, title: "Network Policies", tableId: "network_policies", searchFilters: [{ $0.searchFields }],
      isConfigurable: true, columns: columns)
  }

  static func columns(_ context: ResourceContext) -> [ResourceColumn<NetworkPolicy>] {
    [
      .text(id: Column.name, title: "Name", minWidth: 120, idealWidth: 240) { $0.name },
      .namespace(context: context),
      .text(id: Column.types, title: "Policy Types", minWidth: 100, idealWidth: 160, sortable: false) {
        $0.types.joined(separator: ", ")
      },
      .age(id: Column.age),
    ]
  }
}

/// What the details of a network policy write.
enum NetworkPolicyLogic {
  /// `cidr: 10.0.0.0/8, except: 10.1.0.0/16`, or `nil` without a CIDR.
  static func ipBlockText(_ block: NetworkPolicyPeer.IPBlock?) -> String? {
    guard let block, !block.cidr.isEmpty else { return nil }
    var items = ["cidr: \(block.cidr)"]
    if let except = block.except, !except.isEmpty { items.append("except: \(except.joined(separator: ", "))") }
    return items.joined(separator: ", ")
  }

  /// `TCP:80` and `:90` for a range; a missing protocol is TCP and a missing port is `<all>`.
  static func portText(_ port: NetworkPolicyPort) -> String {
    let number = port.port.map { "\($0)" } ?? "<all>"
    return "\(port.protocolName ?? "TCP"):\(number)" + (port.endPort.map { ":\($0)" } ?? "")
  }

  /// The lines of a selector: each label, each expression with its values nested, or `(empty)`.
  static func selectorLines(_ selector: LabelSelector) -> [String] {
    var lines = JSKeyOrder.entries(selector.matchLabels ?? [:]).map { "\($0.key): \($0.value)" }
    for expression in selector.matchExpressions ?? [] {
      switch expression.operator {
      case "DoesNotExist", "Exists":
        lines.append("\(expression.key) (\(expression.operator))")
      case "In", "NotIn":
        lines.append("\(expression.key) (\(expression.operator))")
        lines += (expression.values ?? []).map { "    \($0)" }
      default:
        break
      }
    }
    if (selector.matchLabels ?? [:]).isEmpty && (selector.matchExpressions ?? []).isEmpty { lines.append("(empty)") }
    return lines
  }

  /// The text of the Pod Selector row when the policy has no labels to match.
  static let emptyPodSelector = "(empty) (Allowing the specific traffic to all pods in this namespace)"
}

/// The pod selector, and the ingress and egress rules, after the metadata of a policy.
struct NetworkPolicyDetailsSection: View {
  let policy: NetworkPolicy

  var body: some View {
    let labels = policy.matchLabels
    if labels.isEmpty {
      DetailRow("Pod Selector", value: NetworkPolicyLogic.emptyPodSelector)
    } else {
      DetailLabelsRow("Pod Selector", labels: labels)
    }
    if let ingress = policy.spec?.ingress {
      DetailSectionTitle("Ingress")
      ForEach(Array(ingress.enumerated()), id: \.offset) { _, rule in
        NetworkPolicyRuleView(ports: rule.ports, peersTitle: "From", peers: rule.from)
      }
    }
    if let egress = policy.spec?.egress {
      DetailSectionTitle("Egress")
      ForEach(Array(egress.enumerated()), id: \.offset) { _, rule in
        NetworkPolicyRuleView(ports: rule.ports, peersTitle: "To", peers: rule.to)
      }
    }
  }
}

/// One rule of a policy: its ports and its peers.
struct NetworkPolicyRuleView: View {
  let ports: [NetworkPolicyPort]?
  let peersTitle: String
  let peers: [NetworkPolicyPeer]?

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      if let ports {
        NetworkBulletRow(name: "Ports", lines: ports.map(NetworkPolicyLogic.portText))
      }
      if let peers {
        DetailSectionTitle(peersTitle, size: .subtitle)
        ForEach(Array(peers.enumerated()), id: \.offset) { _, peer in
          if let block = NetworkPolicyLogic.ipBlockText(peer.ipBlock) {
            DetailRow("ipBlock", value: block)
          }
          if let selector = peer.namespaceSelector {
            NetworkBulletRow(name: "namespaceSelector", lines: NetworkPolicyLogic.selectorLines(selector))
          }
          if let selector = peer.podSelector {
            NetworkBulletRow(name: "podSelector", lines: NetworkPolicyLogic.selectorLines(selector))
          }
        }
      }
    }
  }
}
