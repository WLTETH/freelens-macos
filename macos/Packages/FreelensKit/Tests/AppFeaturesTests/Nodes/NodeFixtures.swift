/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation
import KubeKit

@testable import AppFeatures

/// Nodes and pods as the API sends them.
enum NodeFixtures {
  static func decode<T: Decodable>(_ type: T.Type, _ json: String) -> T {
    WorkloadFixtures.decode(type, json)
  }

  static func nodeJSON(
    _ name: String = "n1", labels: String = "", annotations: String = "", unschedulable: Bool = false,
    status: String =
      #""capacity":{"cpu":"4","memory":"8Gi","pods":"110","ephemeral-storage":"100Gi"},"allocatable":{"cpu":"3800m","memory":"7Gi","pods":"110"},"conditions":[{"type":"Ready","status":"True","lastTransitionTime":"2026-01-01T10:00:00Z"}]"#
  ) -> String {
    let labelPart = labels.isEmpty ? "" : #","labels":{\#(labels)}"#
    let annotationPart = annotations.isEmpty ? "" : #","annotations":{\#(annotations)}"#
    return
      #"{"apiVersion":"v1","kind":"Node","metadata":{"name":"\#(name)","uid":"uid-\#(name)","creationTimestamp":"2026-01-01T10:00:00Z","selfLink":"/api/v1/nodes/\#(name)"\#(labelPart)\#(annotationPart)},"spec":{\#(unschedulable ? #""unschedulable":true"# : "")},"status":{\#(status)}}"#
  }

  static func node(
    _ name: String = "n1", labels: String = "", annotations: String = "", unschedulable: Bool = false
  ) -> Node {
    decode(Node.self, nodeJSON(name, labels: labels, annotations: annotations, unschedulable: unschedulable))
  }

  /// A pod on a node, with the requests of its one container.
  static func pod(
    _ name: String, node: String = "n1", namespace: String = "default", phase: String = "Running",
    cpu: String? = nil, memory: String? = nil
  ) -> Pod {
    var requests: [String] = []
    if let cpu { requests.append(#""cpu":"\#(cpu)""#) }
    if let memory { requests.append(#""memory":"\#(memory)""#) }
    let resources = requests.isEmpty ? "" : #","resources":{"requests":{\#(requests.joined(separator: ","))}}"#
    return decode(
      Pod.self,
      #"{"apiVersion":"v1","kind":"Pod","metadata":{"name":"\#(name)","namespace":"\#(namespace)","uid":"uid-\#(name)","creationTimestamp":"2026-01-01T10:00:00Z"},"spec":{"nodeName":"\#(node)","containers":[{"name":"c","image":"nginx"\#(resources)}]},"status":{"phase":"\#(phase)"}}"#
    )
  }
}
