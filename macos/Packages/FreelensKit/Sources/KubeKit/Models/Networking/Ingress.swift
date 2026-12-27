/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation
import SidecarClient

/// A backend of an ingress, in the shape of `extensions/v1beta1` (`serviceName`, `servicePort`)
/// or of `networking.k8s.io/v1` (`service`), or a `resource`.
public struct IngressBackend: Codable, Sendable, Equatable {
  public struct Service: Codable, Sendable, Equatable {
    public struct Port: Codable, Sendable, Equatable {
      public var name: String?
      public var number: Int?
    }

    public var name: String
    public var port: Port?
  }

  public var serviceName: String?
  public var servicePort: IntOrString?
  public var service: Service?
  public var resource: IngressResource?

  public struct IngressResource: Codable, Sendable, Equatable {
    public var apiGroup: String?
    public var kind: String
    public var name: String
  }

  /// `getBackendServiceNamePort`: `name:port`, or `<unknown>`.
  public var serviceNamePort: String {
    if let serviceName { return "\(serviceName):\(servicePort?.description ?? "undefined")" }
    if let service {
      let port = service.port?.number.map(String.init) ?? service.port?.name ?? "undefined"
      return "\(service.name):\(port)"
    }
    return "<unknown>"
  }
}

public struct HTTPIngressPath: Codable, Sendable, Equatable {
  public var pathType: String?
  public var path: String?
  public var backend: IngressBackend?
}

public struct IngressRule: Codable, Sendable, Equatable {
  public struct HTTP: Codable, Sendable, Equatable {
    public var paths: [HTTPIngressPath]?
  }

  public var host: String?
  public var http: HTTP?
}

public struct IngressTLS: Codable, Sendable, Equatable {
  public var hosts: [String]?
  public var secretName: String?
}

public struct IngressSpec: Codable, Sendable, Equatable {
  public var ingressClassName: String?
  public var tls: [IngressTLS]?
  public var rules: [IngressRule]?
  public var backend: IngressBackend?
  public var defaultBackend: IngressBackend?
}

public struct IngressStatus: Codable, Sendable, Equatable {
  public struct LoadBalancer: Codable, Sendable, Equatable {
    public var ingress: [LoadBalancerIngress]?
  }

  public var loadBalancer: LoadBalancer?
}

/// `ComputedIngressRoute`: one path of one rule.
public struct ComputedIngressRoute: Sendable, Equatable {
  public var displayAsLink: Bool
  public var pathname: String
  public var url: String
  public var service: String
}

/// `Ingress` of `packages/kube-object`.
public struct Ingress: KubeModel {
  public static let resource = KubeResource(
    group: "networking.k8s.io", version: "v1", plural: "ingresses", kind: "Ingress", isNamespaced: true)
  // For Kubernetes before 1.19.
  public static let versionOptions = KubeVersionOptions(
    checkPreferredVersion: true, fallbackApiBases: ["/apis/extensions/v1beta1/ingresses"])
  public static let ingressClassAnnotation = "kubernetes.io/ingress.class"

  public var kind: String?
  public var apiVersion: String?
  public var metadata: KubeMetadata
  public var spec: IngressSpec?
  public var status: IngressStatus?

  public var rules: [IngressRule] { spec?.rules ?? [] }

  /// `getIngressClassName()`: the spec, else the legacy annotation.
  public var ingressClassName: String? { spec?.ingressClassName ?? metadata.annotations?[Self.ingressClassAnnotation] }

  /// `computeRouteDeclarations`.
  public var routeDeclarations: [ComputedIngressRoute] {
    let scheme = (spec?.tls ?? []).isEmpty ? "http" : "https"
    return rules.flatMap { rule in
      let host = rule.host ?? "*"
      return (rule.http?.paths ?? []).map { path in
        let pathname = path.path ?? "/"
        return ComputedIngressRoute(
          displayAsLink: !host.contains("*"), pathname: pathname, url: "\(scheme)://\(host)\(pathname)",
          service: path.backend.map(\.serviceNamePort) ?? "<unknown>")
      }
    }
  }

  /// `getRoutes()`: `url ⇢ service`.
  public var routes: [String] { routeDeclarations.map { "\($0.url) ⇢ \($0.service)" } }

  /// `getServiceNamePort()`: the default backend, else the legacy one; `nil` without both parts.
  public var serviceNamePort: (serviceName: String, servicePort: IntOrString)? {
    let service = spec?.defaultBackend?.service
    guard let name = service?.name ?? spec?.backend?.serviceName, !name.isEmpty else { return nil }
    let port: IntOrString? = service?.port?.number.map { .int($0) } ?? service?.port?.name.map { .string($0) }
      ?? spec?.backend?.servicePort
    switch port {
    case nil, .int(0)?, .string("")?: return nil
    case let port?: return (name, port)
    }
  }

  /// `getHosts()`.
  public var hosts: [String] { rules.compactMap(\.host).filter { !$0.isEmpty } }

  /// `getPorts()`: `80` when a rule has HTTP, `443` with TLS, else the port of the backend.
  public var ports: String {
    var ports: [String] = []
    let servicePort: IntOrString? = spec?.defaultBackend?.service?.port?.number.map { .int($0) } ?? spec?.backend?.servicePort

    if !rules.isEmpty {
      if rules.contains(where: { $0.http != nil }) { ports.append("80") }
    } else if let servicePort {
      // `Number(servicePort)`
      switch servicePort {
      case .int(let number): ports.append(String(number))
      case .string(let text): ports.append(Double(text).map { $0.rounded() == $0 ? String(Int($0)) : String($0) } ?? "NaN")
      }
    }
    if !(spec?.tls ?? []).isEmpty { ports.append("443") }
    return ports.joined(separator: ", ")
  }

  /// `getLoadBalancers()`: the hostname of each address, else its IP.
  public var loadBalancers: [String] {
    (status?.loadBalancer?.ingress ?? []).compactMap { address in
      [address.hostname, address.ip].compactMap { $0 }.first { !$0.isEmpty }
    }
  }
}

public struct IngressClassSpec: Codable, Sendable, Equatable {
  public struct Parameters: Codable, Sendable, Equatable {
    public var apiGroup: String?
    public var scope: String?
    public var kind: String?
    public var name: String?
    public var namespace: String?
  }

  public var controller: String?
  public var parameters: Parameters?
}

/// `IngressClass` of `packages/kube-object`.
public struct IngressClass: KubeModel {
  public static let resource = KubeResource(
    group: "networking.k8s.io", version: "v1", plural: "ingressclasses", kind: "IngressClass", isNamespaced: false)
  public static let versionOptions = KubeVersionOptions(
    checkPreferredVersion: true, fallbackApiBases: ["/apis/extensions/v1beta1/ingressclasses"])
  public static let isDefaultAnnotation = "ingressclass.kubernetes.io/is-default-class"

  public var kind: String?
  public var apiVersion: String?
  public var metadata: KubeMetadata
  public var spec: IngressClassSpec?

  public var controller: String { spec?.controller ?? "" }
  public var isDefault: Bool { metadata.annotations?[Self.isDefaultAnnotation] == "true" }
}

public struct NetworkPolicyPeer: Codable, Sendable, Equatable {
  public struct IPBlock: Codable, Sendable, Equatable {
    public var cidr: String
    public var except: [String]?
  }

  public var ipBlock: IPBlock?
  public var namespaceSelector: LabelSelector?
  public var podSelector: LabelSelector?
}

public struct NetworkPolicyPort: Codable, Sendable, Equatable {
  public var protocolName: String?
  public var port: IntOrString?
  public var endPort: Int?

  private enum CodingKeys: String, CodingKey {
    case port, endPort
    case protocolName = "protocol"
  }
}

public struct NetworkPolicyRule: Codable, Sendable, Equatable {
  /// The peers: `from` of an ingress rule, `to` of an egress rule.
  public var from: [NetworkPolicyPeer]?
  public var to: [NetworkPolicyPeer]?
  public var ports: [NetworkPolicyPort]?
}

public struct NetworkPolicySpec: Codable, Sendable, Equatable {
  public var podSelector: LabelSelector?
  public var policyTypes: [String]?
  public var ingress: [NetworkPolicyRule]?
  public var egress: [NetworkPolicyRule]?
}

/// `NetworkPolicy` of `packages/kube-object`.
public struct NetworkPolicy: KubeModel {
  public static let resource = KubeResource(
    group: "networking.k8s.io", version: "v1", plural: "networkpolicies", kind: "NetworkPolicy", isNamespaced: true)

  public var kind: String?
  public var apiVersion: String?
  public var metadata: KubeMetadata
  public var spec: NetworkPolicySpec?

  /// `getMatchLabels()`: `key:value`.
  public var matchLabels: [String] { spec?.podSelector?.matchLabelStrings ?? [] }
  public var types: [String] { spec?.policyTypes ?? [] }
}

public struct EndpointSliceEndpoint: Codable, Sendable, Equatable {
  public struct Conditions: Codable, Sendable, Equatable {
    public var ready: Bool?
    public var serving: Bool?
    public var terminating: Bool?
  }

  public var addresses: [String]?
  public var conditions: Conditions?
  public var deprecatedTopology: [String: String]?
  public var hints: JSONValue?
  public var hostname: String?
  public var nodeName: String?
  public var targetRef: ObjectReference?
  public var zone: String?
}

public struct EndpointSlicePort: Codable, Sendable, Equatable {
  public var appProtocol: String?
  public var name: String?
  public var protocolName: String?
  public var port: Int?

  private enum CodingKeys: String, CodingKey {
    case appProtocol, name, port
    case protocolName = "protocol"
  }
}

/// `EndpointSlice` of `packages/kube-object`: no spec, the fields are top level.
public struct EndpointSlice: KubeModel {
  public static let resource = KubeResource(
    group: "discovery.k8s.io", version: "v1", plural: "endpointslices", kind: "EndpointSlice", isNamespaced: true)

  public var kind: String?
  public var apiVersion: String?
  public var metadata: KubeMetadata
  public var addressType: String?
  public var endpoints: [EndpointSliceEndpoint]?
  public var ports: [EndpointSlicePort]?

  /// `getPortsString()`: `port/protocol`, `TCP` without a protocol.
  public var portsString: String {
    (ports ?? []).compactMap { port in port.port.map { "\($0)/\(port.protocolName ?? "TCP")" } }.joined(separator: ", ")
  }

  /// `getEndpointsString()`: every address of every endpoint.
  public var endpointsString: String { (endpoints ?? []).flatMap { $0.addresses ?? [] }.joined(separator: ", ") }
}
