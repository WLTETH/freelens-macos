/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import DesignSystem
import Foundation
import KubeKit
import SidecarClient
import Synchronization

@testable import AppFeatures

/// A cluster that serves `networking.k8s.io/v1` for discovery and records the writes it gets, which it
/// answers with their body.
final class NetworkingTransport: KubeTransport {
  private let recorded = Mutex<[KubeRequest]>([])

  var requests: [KubeRequest] { recorded.withLock { $0 } }

  func send(_ request: KubeRequest) async throws -> KubeResponse {
    recorded.withLock { $0.append(request) }
    switch request.path.split(separator: "/apis/", maxSplits: 1).last.map { "/apis/" + $0 } ?? request.path {
    case "/apis/networking.k8s.io":
      let version = #"{"groupVersion":"networking.k8s.io/v1","version":"v1"}"#
      return KubeResponse(status: 200, body: Data(#"{"preferredVersion":\#(version),"versions":[\#(version)]}"#.utf8))
    case "/apis/networking.k8s.io/v1":
      return KubeResponse(status: 200, body: Data(#"{"resources":[{"name":"ingressclasses"},{"name":"ingresses"}]}"#.utf8))
    default:
      return KubeResponse(status: 200, body: request.body ?? Data(#"{"kind":"List","items":[]}"#.utf8))
    }
  }

  func stream(_ request: KubeRequest) async throws -> KubeStreamResponse {
    let (lines, _) = AsyncThrowingStream<Data, Error>.makeStream()
    return KubeStreamResponse(status: 200, lines: lines)
  }
}

@MainActor
enum NetworkFixtures {
  static func object<T: Decodable>(_ json: String) -> T { ConfigFixtures.object(json) }

  static func context(transport: any KubeTransport = EchoTransport()) -> ResourceContext {
    let session = ResourceKitFixtures.session(transport: transport)
    let resources = ClusterResources(
      registrations: NetworkResources.registrations, notifications: nil, defaults: ResourceKitFixtures.defaults())
    return ResourceContext(
      clusterId: session.clusterId, page: "/services", session: session,
      frame: ClusterFrameModel(defaults: ResourceKitFixtures.defaults()), resources: resources, navigate: { _ in })
  }

  /// The sort key a column gives an object.
  static func key<T: KubeModel>(_ columns: [ResourceColumn<T>], _ id: String, _ object: T) -> SortKey? {
    columns.first { $0.id == id }?.sortKey?(object)
  }

  static func metadata(_ name: String, namespace: String? = "default", extra: String = "") -> String {
    ConfigFixtures.metadata(name, namespace: namespace, extra: extra)
  }

  static func service(
    _ name: String = "web", spec: String = "", status: String = #""status":{}"#
  ) -> Service {
    let defaultSpec =
      #""spec":{"type":"ClusterIP","clusterIP":"10.0.0.7","selector":{"app":"web"},"ports":[{"name":"http","port":80,"targetPort":8080,"protocol":"TCP"},{"port":443,"targetPort":8443,"protocol":"TCP"}],"sessionAffinity":"None"}"#
    return object(#"{"apiVersion":"v1","kind":"Service",\#(metadata(name)),\#(spec.isEmpty ? defaultSpec : spec),\#(status)}"#)
  }

  static func endpoints(_ name: String = "web") -> Endpoints {
    object(
      #"""
      {"apiVersion":"v1","kind":"Endpoints",\#(metadata(name)),"subsets":[
        {"addresses":[{"ip":"10.1.0.4","hostname":"web-0","targetRef":{"kind":"Pod","name":"web-0","namespace":"default"}},{"ip":"fd00::4"}],
         "notReadyAddresses":[{"ip":"10.1.0.5"}],
         "ports":[{"name":"http","port":8080,"protocol":"TCP"}]},
        {"addresses":[{"ip":"10.1.0.6"}],"ports":[{"port":9090}]}]}
      """#)
  }

  static func slice(_ name: String = "web-abc", owner: String = "web") -> EndpointSlice {
    object(
      #"""
      {"apiVersion":"discovery.k8s.io/v1","kind":"EndpointSlice",
       \#(metadata(name, extra: #","ownerReferences":[{"apiVersion":"v1","kind":"Service","name":"\#(owner)","uid":"u1"}]"#)),
       "addressType":"IPv4",
       "endpoints":[{"addresses":["10.1.0.4"],"hostname":"web-0","nodeName":"node-a","zone":"z1",
          "targetRef":{"kind":"Pod","name":"web-0","namespace":"default"},"conditions":{"ready":true,"serving":true,"terminating":false}},
          {"addresses":["10.1.0.5","10.1.0.6"],"conditions":{"terminating":true}}],
       "ports":[{"name":"http","port":8080,"protocol":"TCP"},{"port":53,"protocol":"UDP"}]}
      """#)
  }

  static func ingress(_ name: String = "site", spec: String? = nil) -> Ingress {
    let defaultSpec = #"""
      "spec":{"ingressClassName":"nginx","tls":[{"hosts":["a.example.com"],"secretName":"tls-a"}],
       "rules":[{"host":"a.example.com","http":{"paths":[{"path":"/","pathType":"Prefix","backend":{"service":{"name":"web","port":{"number":80}}}},
                                                       {"path":"/api","backend":{"service":{"name":"api","port":{"name":"http"}}}}]}},
                {"host":"*.example.com","http":{"paths":[{"backend":{"service":{"name":"wild","port":{"number":80}}}}]}}]},
      "status":{"loadBalancer":{"ingress":[{"ip":"1.2.3.4"},{"hostname":"lb.example.com"},{"ip":"5.6.7.8"}]}}
      """#
    return object(#"{"apiVersion":"networking.k8s.io/v1","kind":"Ingress",\#(metadata(name)),\#(spec ?? defaultSpec)}"#)
  }

  static func ingressClass(_ name: String = "nginx", isDefault: Bool = false, parameters: Bool = true) -> IngressClass {
    let annotation = isDefault ? #","annotations":{"ingressclass.kubernetes.io/is-default-class":"true"}"# : ""
    let params =
      parameters ? #","parameters":{"apiGroup":"k8s.example.net","kind":"IngressParameter","name":"cfg","scope":"Namespace","namespace":"infra"}"# : ""
    return object(
      #"{"apiVersion":"networking.k8s.io/v1","kind":"IngressClass",\#(metadata(name, namespace: nil, extra: annotation)),"spec":{"controller":"example.com/ingress-controller"\#(params)}}"#
    )
  }

  static func policy(_ name: String = "deny") -> NetworkPolicy {
    object(
      #"""
      {"apiVersion":"networking.k8s.io/v1","kind":"NetworkPolicy",\#(metadata(name)),
       "spec":{"podSelector":{"matchLabels":{"app":"web","tier":"fe"}},"policyTypes":["Ingress","Egress"],
        "ingress":[{"from":[{"ipBlock":{"cidr":"10.0.0.0/8","except":["10.1.0.0/16"]}},
                            {"namespaceSelector":{"matchLabels":{"team":"a"}},"podSelector":{}}],
                    "ports":[{"protocol":"UDP","port":53},{"port":8000,"endPort":8100},{}]}],
        "egress":[{"to":[{"podSelector":{"matchExpressions":[{"key":"env","operator":"In","values":["prod","stage"]},{"key":"debug","operator":"DoesNotExist"}]}}]}]}}
      """#)
  }
}
