/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation
import KubeKit
import SidecarClient

@testable import AppFeatures

enum PodFixtures {
  /// A pod with the fields of `spec` and `status` given, and the metadata of a pod in `default`.
  static func pod(
    _ name: String = "web", namespace: String = "default", uid: String? = nil, created: String? = "2026-01-01T10:00:00Z",
    annotations: [String: String] = [:], owners: [JSONValue] = [], deletionTimestamp: String? = nil,
    finalizers: [String] = [], spec: [String: JSONValue] = [:], status: [String: JSONValue] = [:]
  ) -> Pod {
    var metadata: [String: JSONValue] = [
      "name": .string(name), "namespace": .string(namespace), "uid": .string(uid ?? "uid-\(name)"),
      "selfLink": .string("/api/v1/namespaces/\(namespace)/pods/\(name)"),
    ]
    if let created { metadata["creationTimestamp"] = .string(created) }
    if !annotations.isEmpty { metadata["annotations"] = .object(annotations.mapValues { .string($0) }) }
    if !owners.isEmpty { metadata["ownerReferences"] = .array(owners) }
    if let deletionTimestamp { metadata["deletionTimestamp"] = .string(deletionTimestamp) }
    if !finalizers.isEmpty { metadata["finalizers"] = .array(finalizers.map { .string($0) }) }
    return ClusterFixtures.decode(
      Pod.self,
      [
        "apiVersion": "v1", "kind": "Pod", "metadata": .object(metadata), "spec": .object(spec),
        "status": .object(status),
      ])
  }

  static func container(_ name: String, ports: [JSONValue] = [], extra: [String: JSONValue] = [:]) -> JSONValue {
    var members: [String: JSONValue] = ["name": .string(name), "image": .string("\(name):1")]
    if !ports.isEmpty { members["ports"] = .array(ports) }
    for (key, value) in extra { members[key] = value }
    return .object(members)
  }

  static func status(
    _ name: String, running: Bool = false, waiting: String? = nil, terminated: (reason: String, exitCode: Int)? = nil,
    ready: Bool = false, restarts: Int = 0, lastTerminated: Bool = false
  ) -> JSONValue {
    var members: [String: JSONValue] = [
      "name": .string(name), "ready": .bool(ready), "restartCount": .number(Double(restarts)),
    ]
    if running {
      members["state"] = ["running": ["startedAt": "2026-01-01T10:00:00Z"]]
    } else if let waiting {
      members["state"] = ["waiting": ["reason": .string(waiting)]]
    } else if let terminated {
      members["state"] = [
        "terminated": ["reason": .string(terminated.reason), "exitCode": .number(Double(terminated.exitCode))]
      ]
    }
    if lastTerminated { members["lastState"] = ["terminated": ["reason": "Error", "exitCode": 1]] }
    return .object(members)
  }

  static func readyCondition(_ status: String = "True") -> JSONValue {
    ["type": "Ready", "status": .string(status)]
  }

  /// A running, ready pod with one container.
  static func running(_ name: String = "web") -> Pod {
    pod(
      name, spec: ["containers": [container("app", ports: [["containerPort": 8080, "name": "http"]])]],
      status: [
        "phase": "Running", "conditions": [readyCondition()],
        "containerStatuses": [status("app", running: true, ready: true)],
      ])
  }

  static func podMetrics(_ name: String, namespace: String = "default", containers: [(String, String, String)])
    -> PodMetrics
  {
    ClusterFixtures.decode(
      PodMetrics.self,
      [
        "apiVersion": "metrics.k8s.io/v1beta1", "kind": "PodMetrics",
        "metadata": ["name": .string(name), "namespace": .string(namespace)],
        "containers": .array(
          containers.map { ["name": .string($0.0), "usage": ["cpu": .string($0.1), "memory": .string($0.2)]] }),
      ])
  }
}
