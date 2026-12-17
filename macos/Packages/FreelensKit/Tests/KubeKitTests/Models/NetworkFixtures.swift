/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation

@testable import KubeKit

extension ModelFixtures {
  /// Networking, RBAC and storage.
  static let networkTypes: [any KubeModel.Type] = [
    Ingress.self, IngressClass.self, NetworkPolicy.self, EndpointSlice.self, Role.self, RoleBinding.self,
    ClusterRole.self, ClusterRoleBinding.self, StorageClass.self,
  ]

  static let networkJSON: [String: String] = [
    "Ingress": object(
      "Ingress", "networking.k8s.io/v1",
      #","spec":{"rules":[{"host":"a.example","http":{"paths":[{"path":"/","pathType":"Prefix","backend":{"service":{"name":"web","port":{"number":80}}}}]}}]}"#),
    "IngressClass": object("IngressClass", "networking.k8s.io/v1", namespace: nil, #","spec":{"controller":"example.com/ctl"}"#),
    "NetworkPolicy": object(
      "NetworkPolicy", "networking.k8s.io/v1",
      #","spec":{"podSelector":{"matchLabels":{"a":"b"}},"policyTypes":["Ingress"],"ingress":[{"from":[{"ipBlock":{"cidr":"10.0.0.0/8"}}],"ports":[{"protocol":"TCP","port":80}]}]}"#),
    "EndpointSlice": object(
      "EndpointSlice", "discovery.k8s.io/v1",
      #","addressType":"IPv4","endpoints":[{"addresses":["10.0.0.1"],"conditions":{"ready":true}}],"ports":[{"port":80,"protocol":"TCP"}]"#),
    "Role": object("Role", "rbac.authorization.k8s.io/v1", #","rules":[{"verbs":["get"],"resources":["pods"],"apiGroups":[""]}]"#),
    "RoleBinding": object(
      "RoleBinding", "rbac.authorization.k8s.io/v1",
      #","subjects":[{"kind":"User","name":"u"}],"roleRef":{"apiGroup":"rbac.authorization.k8s.io","kind":"Role","name":"r"}"#),
    "ClusterRole": object(
      "ClusterRole", "rbac.authorization.k8s.io/v1", namespace: nil,
      #","rules":[{"verbs":["*"]}],"aggregationRule":{"clusterRoleSelectors":[{"matchLabels":{"a":"b"}}]}"#),
    "ClusterRoleBinding": object(
      "ClusterRoleBinding", "rbac.authorization.k8s.io/v1", namespace: nil,
      #","subjects":[{"kind":"Group","name":"g"}],"roleRef":{"kind":"ClusterRole","name":"c"}"#),
    "StorageClass": object(
      "StorageClass", "storage.k8s.io/v1", namespace: nil, #","provisioner":"ebs.csi.aws.com","reclaimPolicy":"Retain""#),
  ]
}
