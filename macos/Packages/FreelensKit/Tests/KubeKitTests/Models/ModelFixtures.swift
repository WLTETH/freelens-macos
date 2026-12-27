/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation
import Testing

@testable import KubeKit

/// One list of every model, so that a model left out of it fails `everyModelHasAFixture`. A
/// fixture is the object as the API server sends it from a `get`: with its kind.
enum ModelFixtures {
  static let types: [any KubeModel.Type] = coreTypes + workloadTypes + networkTypes + clusterTypes

  static let coreTypes: [any KubeModel.Type] = [
    Pod.self, Node.self, Namespace.self, Service.self, Endpoints.self, ConfigMap.self, Secret.self,
    ServiceAccount.self, PersistentVolume.self, PersistentVolumeClaim.self, ResourceQuota.self, LimitRange.self,
    ReplicationController.self, KubeEvent.self, ComponentStatus.self,
  ]

  static let json: [String: String] = coreJSON.merging(workloadJSON) { first, _ in first }.merging(networkJSON) { first, _ in first }.merging(clusterJSON) { first, _ in first }

  static func object(_ kind: String, _ apiVersion: String, namespace: String? = "ns", _ rest: String = "") -> String {
    let ns = namespace.map { #","namespace":"\#($0)""# } ?? ""
    return
      #"{"kind":"\#(kind)","apiVersion":"\#(apiVersion)","metadata":{"name":"x"\#(ns),"uid":"u-1","resourceVersion":"5","creationTimestamp":"2026-01-02T03:04:05Z"}\#(rest)}"#
  }

  static let coreJSON: [String: String] = [
    "Pod": object(
      "Pod", "v1",
      #","spec":{"containers":[{"name":"app","image":"nginx","ports":[{"name":"http","containerPort":80}]}],"nodeName":"n1"},"status":{"phase":"Running"}"#),
    "Node": object("Node", "v1", namespace: nil, #","status":{"capacity":{"cpu":"4","memory":"8Gi"}}"#),
    "Namespace": object("Namespace", "v1", namespace: nil, #","status":{"phase":"Active"}"#),
    "Service": object("Service", "v1", #","spec":{"clusterIP":"10.0.0.1","ports":[{"port":80,"targetPort":8080}]}"#),
    "Endpoints": object("Endpoints", "v1", #","subsets":[{"addresses":[{"ip":"10.1.1.1"}],"ports":[{"port":80}]}]"#),
    "ConfigMap": object("ConfigMap", "v1", #","data":{"a":"b"}"#),
    "Secret": object("Secret", "v1", #","type":"Opaque","data":{"token":"dA=="}"#),
    "ServiceAccount": object("ServiceAccount", "v1", #","secrets":[{"name":"s"}]"#),
    "PersistentVolume": object(
      "PersistentVolume", "v1", namespace: nil, #","spec":{"capacity":{"storage":"1Gi"}},"status":{"phase":"Bound"}"#),
    "PersistentVolumeClaim": object(
      "PersistentVolumeClaim", "v1", #","spec":{"resources":{"requests":{"storage":"1Gi"}}},"status":{"phase":"Bound"}"#),
    "ResourceQuota": object("ResourceQuota", "v1", #","spec":{"hard":{"pods":"10"}}"#),
    "LimitRange": object("LimitRange", "v1", #","spec":{"limits":[{"type":"Container","max":{"cpu":"1"}}]}"#),
    "ReplicationController": object("ReplicationController", "v1", #","spec":{"replicas":2}"#),
    "Event": object("Event", "v1", #","involvedObject":{"kind":"Pod","name":"x"},"type":"Warning","count":3"#),
    "ComponentStatus": object("ComponentStatus", "v1", namespace: nil, #","conditions":[{"type":"Healthy","status":"True"}]"#),
  ]
}

func decode<T: KubeModel>(_ type: T.Type = T.self, _ json: String) throws -> T {
  try JSONDecoder().decode(T.self, from: Data(json.utf8))
}
