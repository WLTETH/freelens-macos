/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation
import KubeKit
import SidecarClient

@testable import AppFeatures

/// Definitions and objects of custom resources, as the API server sends them.
@MainActor
enum CustomResourceFixtures {
  static func decode<T: Decodable>(_ json: String) -> T {
    do {
      return try JSONDecoder().decode(T.self, from: Data(json.utf8))
    } catch {
      fatalError("Fixture does not decode: \(error)")
    }
  }

  /// `widgets.example.com`, namespaced, with `v1` stored and `v1beta1` served, and printer columns
  /// that differ between the versions.
  static func widgetDefinition(scope: String = "Namespaced", unserved: Bool = false) -> CustomResourceDefinition {
    decode(
      """
      {"apiVersion":"apiextensions.k8s.io/v1","kind":"CustomResourceDefinition",
       "metadata":{"name":"widgets.example.com","uid":"crd-widgets","creationTimestamp":"2026-01-01T10:00:00Z",
         "selfLink":"/apis/apiextensions.k8s.io/v1/customresourcedefinitions/widgets.example.com"},
       "spec":{"group":"example.com","scope":"\(scope)",
         "names":{"kind":"Widget","listKind":"WidgetList","plural":"widgets","singular":"widget","shortNames":["wd","wg"]},
         "versions":[
           {"name":"v1beta1","served":true,"storage":false,
            "additionalPrinterColumns":[{"name":"Old","type":"string","jsonPath":".spec.old"}]},
           {"name":"v1","served":\(unserved ? "false" : "true"),"storage":true,
            "schema":{"openAPIV3Schema":{"type":"object","properties":{"spec":{"type":"object"}}}},
            "additionalPrinterColumns":[
              {"name":"Replicas","type":"integer","jsonPath":".spec.replicas"},
              {"name":"ready state","type":"string","jsonPath":".status.conditions[?(@.type=='Ready')].status"},
              {"name":"Details","type":"string","priority":1,"jsonPath":".spec.details"},
              {"name":"Age","type":"date","jsonPath":".metadata.creationTimestamp"}]}]},
       "status":{"storedVersions":["v1"],"conditions":[{"type":"Established","status":"True"}]}}
      """)
  }

  /// `sheep.example.org`, cluster-wide, with an irregular plural.
  static func sheepDefinition() -> CustomResourceDefinition {
    decode(
      """
      {"apiVersion":"apiextensions.k8s.io/v1","kind":"CustomResourceDefinition",
       "metadata":{"name":"sheep.example.org","uid":"crd-sheep"},
       "spec":{"group":"example.org","scope":"Cluster","names":{"kind":"Sheep","plural":"sheep"},
         "versions":[{"name":"v1alpha1","served":true,"storage":true}]}}
      """)
  }

  static func gatewayDefinition() -> CustomResourceDefinition {
    decode(
      """
      {"apiVersion":"apiextensions.k8s.io/v1","kind":"CustomResourceDefinition",
       "metadata":{"name":"httproutes.gateway.networking.k8s.io","uid":"crd-routes"},
       "spec":{"group":"gateway.networking.k8s.io","scope":"Namespaced","names":{"kind":"HTTPRoute","plural":"httproutes"},
         "versions":[{"name":"v1","served":true,"storage":true}]}}
      """)
  }

  static func widget(
    _ name: String = "w1", namespace: String = "default", version: String = "v1", spec: String = #"{"replicas":3}"#,
    status: String = #"{"conditions":[{"type":"Ready","status":"True"}]}"#
  ) -> CustomResource {
    decode(
      """
      {"apiVersion":"example.com/\(version)","kind":"Widget",
       "metadata":{"name":"\(name)","namespace":"\(namespace)","uid":"uid-\(name)","creationTimestamp":"2026-01-02T10:00:00Z"},
       "spec":\(spec),"status":\(status)}
      """)
  }

  static func known(_ group: String, _ apiName: String, kind: String, version: String = "v1", namespaced: Bool = true)
    -> ClusterState.KnownResource
  {
    ClusterState.KnownResource(kind: kind, group: group, version: version, apiName: apiName, namespaced: namespaced)
  }
}
