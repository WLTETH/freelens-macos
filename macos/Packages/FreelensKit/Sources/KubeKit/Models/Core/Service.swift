/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation

public struct ServicePort: Codable, Sendable, Equatable {
  public var name: String?
  public var protocolName: String?
  public var appProtocol: String?
  public var port: Int
  public var targetPort: IntOrString?
  public var nodePort: Int?

  private enum CodingKeys: String, CodingKey {
    case name, appProtocol, port, targetPort, nodePort
    case protocolName = "protocol"
  }

  /// `ServicePort.toString()`: `80:8080/TCP`, or `80:30080/TCP` with a node port. The TypeScript
  /// prints `undefined` for a missing protocol; the API server always sends one, so `TCP` here.
  public var summary: String {
    let target = nodePort.map { ":\($0)" } ?? (targetPort.map { $0 != .int(port) ? ":\($0)" : "" } ?? "")
    return "\(port)\(target)/\(protocolName ?? "TCP")"
  }
}

/// `PortStatus`: the state of one port of a load balancer.
public struct PortStatus: Codable, Sendable, Equatable {
  public var port: Int?
  public var protocolName: String?
  public var error: String?

  private enum CodingKeys: String, CodingKey {
    case port, error
    case protocolName = "protocol"
  }
}

public struct LoadBalancerIngress: Codable, Sendable, Equatable {
  public var ip: String?
  public var hostname: String?
  public var ipMode: String?
  public var ports: [PortStatus]?
}

public struct LoadBalancerStatus: Codable, Sendable, Equatable {
  public var ingress: [LoadBalancerIngress]?
  public var conditions: [KubeCondition]?
}

public struct SessionAffinityConfig: Codable, Sendable, Equatable {
  public struct ClientIP: Codable, Sendable, Equatable {
    public var timeoutSeconds: Int?
  }

  public var clientIP: ClientIP?
}

public struct ServiceSpec: Codable, Sendable, Equatable {
  public var ports: [ServicePort]?
  public var selector: [String: String]?
  public var clusterIP: String?
  public var clusterIPs: [String]?
  public var type: String?
  public var externalIPs: [String]?
  public var sessionAffinity: String?
  public var loadBalancerIP: String?
  public var loadBalancerSourceRanges: [String]?
  public var externalName: String?
  public var externalTrafficPolicy: String?
  public var internalTrafficPolicy: String?
  public var healthCheckNodePort: Int?
  public var publishNotReadyAddresses: Bool?
  public var ipFamilies: [String]?
  public var ipFamilyPolicy: String?
  public var allocateLoadBalancerNodePorts: Bool?
  public var loadBalancerClass: String?
  public var trafficDistribution: String?
  public var sessionAffinityConfig: SessionAffinityConfig?
  public var topologyKeys: [String]?
}

public struct ServiceStatus: Codable, Sendable, Equatable {
  public var loadBalancer: LoadBalancerStatus?
}

/// `Service` of `packages/kube-object`.
public struct Service: KubeModel {
  public static let resource = KubeResource(
    group: "", version: "v1", plural: "services", kind: "Service", isNamespaced: true)

  public var kind: String?
  public var apiVersion: String?
  public var metadata: KubeMetadata
  public var spec: ServiceSpec?
  public var status: ServiceStatus?

  public var clusterIP: String? { spec?.clusterIP }
  public var clusterIPs: [String] { spec?.clusterIPs ?? [] }
  public var type: String { spec?.type ?? "-" }
  public var ports: [ServicePort] { spec?.ports ?? [] }
  public var ipFamilies: [String] { spec?.ipFamilies ?? [] }
  public var ipFamilyPolicy: String { spec?.ipFamilyPolicy ?? "" }

  /// `getSelector()`: `key=value`.
  public var selector: [String] { KubeLabels.stringify(spec?.selector) }

  /// `getExternalIps()`: the addresses of the load balancer when it has an ingress list, else
  /// the external IPs of the spec.
  public var externalIPs: [String] {
    if let ingress = status?.loadBalancer?.ingress {
      return ingress.compactMap { $0.ip.flatMap { $0.isEmpty ? nil : $0 } ?? $0.hostname }
    }
    return spec?.externalIPs ?? []
  }

  /// `isActive()`: a load balancer is active once it has an address.
  public var isActive: Bool { type != "LoadBalancer" || !externalIPs.isEmpty }

  /// `getStatus()`.
  public var statusText: String { isActive ? "Active" : "Pending" }
}
