/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import DesignSystem
import Foundation
import KubeKit

/// The object a warning of the cluster overview is about.
public struct ClusterIssueTarget: Equatable, Sendable {
  public var kind: String
  public var name: String
  public var namespace: String?
  public var uid: String?
  /// The path of the object in the Kubernetes API, when the app knows it.
  public var selfLink: String?
}

/// One row of the table of warnings of the cluster overview (`Warning` of `cluster-issues.tsx`).
public struct ClusterIssue: Identifiable, Equatable, Sendable {
  public var id: String
  /// The name of the object the warning is about.
  public var name: String
  /// The kind the table shows in its Type column: the kind of a node, and the kind of the event for
  /// a warning of an event.
  public var kind: String
  public var message: String?
  /// When the node or event was created.
  public var created: Date?
  public var creationTimestamp: String?
  public var target: ClusterIssueTarget

  /// `message ?? "<unknown>"`.
  public var messageText: String { message ?? "<unknown>" }
}

public enum ClusterIssues {
  /// The warnings of the nodes, then those of the events (`warnings` of `NonInjectedClusterIssues`).
  ///
  /// `events` are in the order of the event store: the most recent first.
  public static func warnings(nodes: [Node], events: [KubeEvent], pods: [Pod]) -> [ClusterIssue] {
    let podsByUid = Dictionary(
      pods.compactMap { pod in pod.uid.map { ($0, pod) } }, uniquingKeysWith: { first, _ in first })

    let nodeIssues = nodes.flatMap { node in
      node.warningConditions.map { condition in
        ClusterIssue(
          id: "node/\(node.uid ?? node.name)/\(condition.type)", name: node.name, kind: node.kind ?? "Node",
          message: condition.message, created: node.creationDate, creationTimestamp: node.metadata.creationTimestamp,
          target: ClusterIssueTarget(
            kind: "Node", name: node.name, namespace: nil, uid: node.uid, selfLink: node.selfLink))
      }
    }

    return nodeIssues + eventWarnings(events, podsByUid: podsByUid)
  }

  /// `getWarnings` of the event store: the latest warning of each involved object. A warning about
  /// a pod counts when the pod has issues or a high priority.
  static func eventWarnings(_ events: [KubeEvent], podsByUid: [String: Pod]) -> [ClusterIssue] {
    var latest: [String: KubeEvent] = [:]
    var order: [String] = []
    for event in events where event.isWarning {
      let uid = event.involvedObject?.uid ?? ""
      if latest[uid] == nil {
        latest[uid] = event
        order.append(uid)
      }
    }

    return order.compactMap { uid in
      guard let event = latest[uid] else { return nil }
      if event.involvedObject?.kind == "Pod" {
        // Running pods are wiped out.
        guard let pod = podsByUid[uid], pod.hasIssues || (pod.spec?.priority ?? 0) >= 500_000 else { return nil }
      }
      let object = event.involvedObject
      return ClusterIssue(
        id: "event/\(uid)", name: object?.name ?? "", kind: event.kind ?? "Event", message: event.message,
        created: event.creationDate, creationTimestamp: event.metadata.creationTimestamp,
        target: ClusterIssueTarget(
          kind: object?.kind ?? "", name: object?.name ?? "", namespace: object?.namespace, uid: object?.uid,
          selfLink: nil))
    }
  }

  /// The columns of the table of warnings that sort.
  public enum SortBy: String, Sendable {
    case type, object, age
  }

  /// The value a column sorts by. The age is the creation time, descending in time: the table
  /// sorts by `-getCreationTimestamp()`, so that ascending shows the most recent first. A missing
  /// creation time counts as now.
  public static func sortKey(_ issue: ClusterIssue, by sortBy: SortBy, now: Date = Date()) -> SortKey {
    switch sortBy {
    case .type: .text(issue.kind)
    case .object: .text(issue.name)
    case .age: .number(-(issue.created ?? now).timeIntervalSince1970)
    }
  }

  /// The rows in the order of a column of the table. The default is the object, ascending.
  public static func sorted(_ issues: [ClusterIssue], by sortBy: SortBy, ascending: Bool) -> [ClusterIssue] {
    let now = Date()
    return ListSorting.sorted(issues, by: { sortKey($0, by: sortBy, now: now) }, direction: ascending ? .asc : .desc)
  }
}
