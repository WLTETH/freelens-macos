/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import DesignSystem
import Foundation
import KubeKit
import SwiftUI

/// The endpoints list at `/endpoints` and the details of an endpoints object (`Endpoints` and
/// `EndpointsDetails` of the Electron app).
@MainActor
enum EndpointsResources {
  static let path = "/endpoints"

  static var registrations: [ClusterResourceRegistration] { [.list(path, list)] }

  enum Column {
    static let name = "name"
    static let namespace = "namespace"
    static let endpoints = "endpoints"
    static let age = "age"
  }

  static var kind: ResourceKind<Endpoints> {
    ResourceKind(
      Endpoints.self,
      details: { endpoints, context in AnyView(EndpointsDetailsSection(endpoints: endpoints, context: context)) })
  }

  static var list: ResourceList<Endpoints> {
    ResourceList(
      kind: kind, title: "Endpoints", tableId: "network_endpoints", searchFilters: [{ $0.searchFields }],
      isConfigurable: true, columns: columns)
  }

  static func columns(_ context: ResourceContext) -> [ResourceColumn<Endpoints>] {
    [
      .text(id: Column.name, title: "Name", minWidth: 120, idealWidth: 240) { $0.name },
      .namespace(context: context),
      .text(id: Column.endpoints, title: "Endpoints", minWidth: 160, idealWidth: 320, sortable: false) { $0.summary },
      .age(id: Column.age),
    ]
  }
}

/// A subset of an endpoints object with the lists it always has (`getEndpointSubsets`).
struct EndpointSubsetRows: Equatable {
  var addresses: [EndpointAddress]
  var notReadyAddresses: [EndpointAddress]
  var ports: [EndpointPort]

  static func subsets(of endpoints: Endpoints) -> [EndpointSubsetRows] {
    (endpoints.subsets ?? []).map {
      EndpointSubsetRows(
        addresses: $0.addresses ?? [], notReadyAddresses: $0.notReadyAddresses ?? [], ports: $0.ports ?? [])
    }
  }
}

/// The subsets of an endpoints object, after its metadata.
struct EndpointsDetailsSection: View {
  let endpoints: Endpoints
  let context: ResourceContext

  var body: some View {
    DetailSectionTitle("Subsets")
    ForEach(Array(EndpointSubsetRows.subsets(of: endpoints).enumerated()), id: \.offset) { _, subset in
      EndpointSubsetList(subset: subset, endpoints: endpoints, context: context)
    }
  }
}

/// The addresses, the addresses that are not ready and the ports of one subset (`EndpointSubsetList`).
struct EndpointSubsetList: View {
  let subset: EndpointSubsetRows
  let endpoints: Endpoints
  let context: ResourceContext

  var body: some View {
    VStack(alignment: .leading, spacing: 4) {
      if !subset.addresses.isEmpty {
        Text("Addresses").foregroundStyle(.secondary).padding(.top, 8)
        addressTable(subset.addresses)
      }
      if !subset.notReadyAddresses.isEmpty {
        Text("Not Ready Addresses").foregroundStyle(.secondary).padding(.top, 8)
        addressTable(subset.notReadyAddresses)
      }
      Text("Ports").foregroundStyle(.secondary).padding(.top, 8)
      NetworkTable(
        columns: [
          NetworkTableColumn.text("port", "Port") { String($0.port) },
          NetworkTableColumn.text("name", "Name") { $0.name ?? "" },
          NetworkTableColumn.text("protocol", "Protocol") { $0.protocolName ?? "" },
        ], rows: subset.ports)
    }
    .frame(maxWidth: .infinity, alignment: .leading)
  }

  private func addressTable(_ addresses: [EndpointAddress]) -> some View {
    NetworkTable(
      columns: [
        NetworkTableColumn.text("ip", "IP") { $0.ip },
        NetworkTableColumn.text("host", "Hostname") { $0.hostname ?? "" },
        NetworkTableColumn("target", "Target") { address in
          if let target = address.targetRef {
            ResourceCells.link(
              target.name ?? "",
              to: NetworkText.link(of: target, parentNamespace: endpoints.namespace, context: context),
              context: context)
          }
        },
      ], rows: addresses)
  }
}
