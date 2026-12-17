/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation
import KubeKit

@testable import AppFeatures

/// Access control objects as the API sends them.
enum AccessFixtures {
  static func decode<T: Decodable>(_ type: T.Type, _ json: String) -> T { WorkloadFixtures.decode(type, json) }

  static func subjects(_ json: String) -> [Subject] { decode([Subject].self, json) }

  static let sampleSubjects =
    #"[{"kind":"User","name":"ann","apiGroup":"rbac.authorization.k8s.io"},{"kind":"Group","name":"devs","apiGroup":"rbac.authorization.k8s.io"},{"kind":"ServiceAccount","name":"builder","namespace":"ci"}]"#

  static func roleBinding(
    _ name: String = "rb", namespace: String = "default", subjects: String = sampleSubjects,
    roleKind: String = "Role", roleName: String = "reader"
  ) -> RoleBinding {
    decode(
      RoleBinding.self,
      #"{"apiVersion":"rbac.authorization.k8s.io/v1","kind":"RoleBinding","metadata":{"name":"\#(name)","namespace":"\#(namespace)","uid":"u-\#(name)","creationTimestamp":"2026-01-01T10:00:00Z","labels":{"keep":"me"}},"subjects":\#(subjects),"roleRef":{"apiGroup":"rbac.authorization.k8s.io","kind":"\#(roleKind)","name":"\#(roleName)"}}"#
    )
  }

  static func clusterRoleBinding(_ name: String = "crb", subjects: String = sampleSubjects) -> ClusterRoleBinding {
    decode(
      ClusterRoleBinding.self,
      #"{"apiVersion":"rbac.authorization.k8s.io/v1","kind":"ClusterRoleBinding","metadata":{"name":"\#(name)","uid":"u-\#(name)","creationTimestamp":"2026-01-01T10:00:00Z"},"subjects":\#(subjects),"roleRef":{"apiGroup":"rbac.authorization.k8s.io","kind":"ClusterRole","name":"admin"}}"#
    )
  }

  static func serviceAccount(
    _ name: String = "builder", namespace: String = "ci", secrets: [String] = [], pull: [String] = []
  ) -> ServiceAccount {
    let secretJSON = secrets.map { #"{"name":"\#($0)"}"# }.joined(separator: ",")
    let pullJSON = pull.map { #"{"name":"\#($0)"}"# }.joined(separator: ",")
    return decode(
      ServiceAccount.self,
      #"{"apiVersion":"v1","kind":"ServiceAccount","metadata":{"name":"\#(name)","namespace":"\#(namespace)","uid":"u-\#(name)","creationTimestamp":"2026-01-01T10:00:00Z"},"secrets":[\#(secretJSON)],"imagePullSecrets":[\#(pullJSON)]}"#
    )
  }

  static func secret(_ name: String, namespace: String = "ci", account: String? = nil) -> Secret {
    let notes = account.map { #","annotations":{"kubernetes.io/service-account.name":"\#($0)"}"# } ?? ""
    return decode(
      Secret.self,
      #"{"apiVersion":"v1","kind":"Secret","metadata":{"name":"\#(name)","namespace":"\#(namespace)","uid":"u-\#(name)","creationTimestamp":"2026-01-01T10:00:00Z"\#(notes)},"type":"kubernetes.io/service-account-token","data":{"token":"dG9rZW4="}}"#
    )
  }
}
