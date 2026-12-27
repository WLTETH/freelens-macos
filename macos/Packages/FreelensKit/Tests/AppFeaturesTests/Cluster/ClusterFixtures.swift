/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation
import KubeKit
import SidecarClient

enum ClusterFixtures {
  static func decode<T: Decodable>(_ type: T.Type, _ json: JSONValue) -> T {
    do {
      return try JSONDecoder().decode(type, from: try json.serialized())
    } catch {
      fatalError("Fixture does not decode: \(error)")
    }
  }

  static func node(
    _ name: String, labels: [String: String] = [:], taints: [(String, String)] = [], unschedulable: Bool? = nil,
    ready: String? = nil, nodeInfo: [String: String]? = nil, created: String? = nil
  ) -> Node {
    var metadata: JSONValue = [
      "name": .string(name), "uid": .string("\(name)-uid"), "resourceVersion": "1",
      "selfLink": .string("/api/v1/nodes/\(name)"),
      "labels": .object(labels.mapValues { .string($0) }),
    ]
    if let created, case .object(var members) = metadata {
      members["creationTimestamp"] = .string(created)
      metadata = .object(members)
    }
    var spec: [String: JSONValue] = [
      "taints": .array(taints.map { ["key": .string($0.0), "effect": .string($0.1)] })
    ]
    if let unschedulable { spec["unschedulable"] = .bool(unschedulable) }
    var status: [String: JSONValue] = [:]
    if let ready { status["conditions"] = [["type": "Ready", "status": .string(ready)]] }
    if let nodeInfo { status["nodeInfo"] = .object(nodeInfo.mapValues { .string($0) }) }
    return decode(
      Node.self,
      ["apiVersion": "v1", "kind": "Node", "metadata": metadata, "spec": .object(spec), "status": .object(status)])
  }

  static func linux(_ kubelet: String, architecture: String = "amd64", osImage: String = "Ubuntu 24.04.1 LTS")
    -> [String: String]
  {
    [
      "kubeletVersion": kubelet, "osImage": osImage, "operatingSystem": "linux", "architecture": architecture,
      "containerRuntimeVersion": "containerd://1.7.22",
    ]
  }

  static func event(
    uid: String, name: String, kind: String, type: String = "Warning", message: String = "failed",
    created: String = "2026-01-01T10:00:00Z"
  ) -> KubeEvent {
    decode(
      KubeEvent.self,
      [
        "apiVersion": "v1", "kind": "Event",
        "metadata": ["name": .string("\(name).\(uid)"), "namespace": "default", "creationTimestamp": .string(created)],
        "involvedObject": ["uid": .string(uid), "name": .string(name), "kind": .string(kind), "namespace": "default"],
        "type": .string(type), "message": .string(message),
      ])
  }

  static func pod(uid: String, phase: String, priority: Int? = nil) -> Pod {
    var spec: [String: JSONValue] = [:]
    if let priority { spec["priority"] = .number(Double(priority)) }
    return decode(
      Pod.self,
      [
        "apiVersion": "v1", "kind": "Pod",
        "metadata": ["name": .string("pod-\(uid)"), "namespace": "default", "uid": .string(uid)],
        "spec": .object(spec),
        "status": [
          "phase": .string(phase),
          "conditions": phase == "Running" ? [["type": "Ready", "status": "True"]] : [],
        ],
      ])
  }
}
