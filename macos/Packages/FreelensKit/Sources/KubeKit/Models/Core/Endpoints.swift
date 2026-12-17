/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation

public struct EndpointAddress: Codable, Sendable, Equatable {
  public var hostname: String?
  public var ip: String
  public var nodeName: String?
  public var targetRef: ObjectReference?
}

public struct EndpointPort: Codable, Sendable, Equatable {
  public var appProtocol: String?
  public var name: String?
  public var protocolName: String?
  public var port: Int

  private enum CodingKeys: String, CodingKey {
    case appProtocol, name, port
    case protocolName = "protocol"
  }
}

public struct EndpointSubset: Codable, Sendable, Equatable {
  public var addresses: [EndpointAddress]?
  public var notReadyAddresses: [EndpointAddress]?
  public var ports: [EndpointPort]?

  /// `formatEndpointSubset`: `ip:port` for each address and port; an IPv6 address is in brackets.
  public var formatted: String {
    guard let addresses, let ports else { return "" }
    return addresses.map { address in
      ports.map { port in
        address.ip.contains(":") ? "[\(address.ip)]:\(port.port)" : "\(address.ip):\(port.port)"
      }.joined(separator: ", ")
    }.joined(separator: ", ")
  }
}

/// `Endpoints` of `packages/kube-object`: no spec, the subsets are top level.
public struct Endpoints: KubeModel {
  public static let resource = KubeResource(
    group: "", version: "v1", plural: "endpoints", kind: "Endpoints", isNamespaced: true)

  public var kind: String?
  public var apiVersion: String?
  public var metadata: KubeMetadata
  public var subsets: [EndpointSubset]?

  /// `toString()`.
  public var summary: String {
    let text = (subsets ?? []).map(\.formatted).joined(separator: ", ")
    return text.isEmpty ? "<none>" : text
  }
}
