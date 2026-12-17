/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import DesignSystem
import Foundation
import KubeKit
import SwiftUI

/// The endpoint slices list at `/endpoint-slices` and the details of a slice (`EndpointSlices` and
/// `EndpointSliceDetails` of the Electron app).
@MainActor
enum EndpointSlicesResources {
  static let path = "/endpoint-slices"

  static var registrations: [ClusterResourceRegistration] { [.list(path, list)] }

  enum Column {
    static let name = "name"
    static let namespace = "namespace"
    static let addressType = "addressType"
    static let ports = "ports"
    static let endpoints = "endpoints"
    static let age = "age"
  }

  static var kind: ResourceKind<EndpointSlice> {
    ResourceKind(
      EndpointSlice.self,
      details: { slice, context in AnyView(EndpointSliceDetailsSection(slice: slice, context: context)) })
  }

  static var list: ResourceList<EndpointSlice> {
    ResourceList(
      kind: kind, title: "Endpoint Slices", tableId: "network_endpoint_slices", searchFilters: [{ $0.searchFields }],
      isConfigurable: true, columns: columns)
  }

  static func columns(_ context: ResourceContext) -> [ResourceColumn<EndpointSlice>] {
    [
      .text(id: Column.name, title: "Name", minWidth: 120, idealWidth: 240) { $0.name },
      .namespace(context: context),
      ResourceColumn(
        id: Column.addressType, title: "Address Type", minWidth: 80, idealWidth: 110,
        sortKey: { .optional($0.addressType) }
      ) { ResourceCells.text($0.addressType ?? "") },
      .text(id: Column.ports, title: "Ports", minWidth: 100, idealWidth: 160) { $0.portsString },
      .text(id: Column.endpoints, title: "Endpoints", minWidth: 160, idealWidth: 320) { $0.endpointsString },
      .age(id: Column.age),
    ]
  }
}

/// One address of a slice with the endpoint it belongs to.
struct EndpointSliceAddress {
  var address: String
  var endpoint: EndpointSliceEndpoint
}

/// The addresses and ports of a slice, after its metadata. The section shows once the slice has both
/// lists, as `endpoints && ports` does.
struct EndpointSliceDetailsSection: View {
  let slice: EndpointSlice
  let context: ResourceContext

  /// Every address of every endpoint, one row each.
  static func addresses(of slice: EndpointSlice) -> [EndpointSliceAddress] {
    (slice.endpoints ?? []).flatMap { endpoint in
      (endpoint.addresses ?? []).map { EndpointSliceAddress(address: $0, endpoint: endpoint) }
    }
  }

  /// The conditions of an endpoint that are true, in the order the details show them.
  static func conditions(of endpoint: EndpointSliceEndpoint) -> [String] {
    var names: [String] = []
    if endpoint.conditions?.ready == true { names.append("Ready") }
    if endpoint.conditions?.serving == true { names.append("Serving") }
    if endpoint.conditions?.terminating == true { names.append("Terminating") }
    return names
  }

  static func tone(ofCondition name: String) -> StatusTone {
    switch name {
    case "Ready": .ok
    case "Serving": .info
    default: .terminated
    }
  }

  var body: some View {
    if let endpoints = slice.endpoints, let ports = slice.ports {
      DetailSectionTitle("Endpoints")
      if !endpoints.isEmpty {
        Text("Addresses").foregroundStyle(.secondary).padding(.top, 8)
        NetworkTable(
          columns: [
            NetworkTableColumn.text("ip", "IP") { $0.address },
            NetworkTableColumn.text("host", "Hostname") { $0.endpoint.hostname ?? "" },
            NetworkTableColumn("node", "Node") { row in
              if let node = row.endpoint.nodeName, !node.isEmpty {
                ResourceCells.link(
                  node, to: context.link(kind: "Node", apiVersion: nil, name: node), context: context)
              }
            },
            NetworkTableColumn.text("zone", "Zone") { $0.endpoint.zone ?? "" },
            NetworkTableColumn("target", "Target") { row in
              if let target = row.endpoint.targetRef {
                ResourceCells.link(
                  target.name ?? "",
                  to: NetworkText.link(of: target, parentNamespace: slice.namespace, context: context),
                  context: context)
              }
            },
            NetworkTableColumn("conditions", "Conditions") { row in
              HStack(spacing: 4) {
                ForEach(Self.conditions(of: row.endpoint), id: \.self) { name in
                  Badge(name, size: .small, tone: Self.tone(ofCondition: name))
                }
              }
            },
          ], rows: Self.addresses(of: slice))
      }
      if !ports.isEmpty {
        Text("Ports").foregroundStyle(.secondary).padding(.top, 8)
        NetworkTable(
          columns: [
            NetworkTableColumn.text("port", "Port") { $0.port.map(String.init) ?? "" },
            NetworkTableColumn.text("name", "Name") { $0.name ?? "" },
            NetworkTableColumn.text("protocol", "Protocol") { $0.protocolName ?? "" },
          ], rows: ports)
      }
    }
  }
}
