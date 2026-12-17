/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import DesignSystem
import Foundation
import KubeKit
import SwiftUI

/// The services list at `/services` and the details of a service (`Services` and `ServiceDetails`
/// of the Electron app).
@MainActor
enum ServicesResources {
  static let path = "/services"

  static var registrations: [ClusterResourceRegistration] { [.list(path, list)] }

  enum Column {
    static let name = "name"
    static let namespace = "namespace"
    static let type = "type"
    static let clusterIP = "cluster-ip"
    static let externalIP = "external-ip"
    static let ports = "port"
    static let age = "age"
    static let status = "status"
  }

  static var kind: ResourceKind<Service> {
    ResourceKind(
      Service.self, details: { service, context in AnyView(ServiceDetailsSection(service: service, context: context)) })
  }

  static var list: ResourceList<Service> {
    ResourceList(
      kind: kind, title: "Services", tableId: "network_services",
      searchFilters: [
        { $0.searchFields }, { [$0.selector.joined(separator: " ")] }, { [$0.ports.map(\.summary).joined(separator: " ")] },
      ], isConfigurable: true, columns: columns)
  }

  static func columns(_ context: ResourceContext) -> [ResourceColumn<Service>] {
    [
      .text(id: Column.name, title: "Name", minWidth: 120, idealWidth: 240) { $0.name },
      .namespace(context: context),
      .text(id: Column.type, title: "Type", minWidth: 70, idealWidth: 100) { $0.type },
      ResourceColumn(
        id: Column.clusterIP, title: "Cluster IP", minWidth: 90, idealWidth: 130, sortKey: { .optional($0.clusterIP) }
      ) { ResourceCells.text($0.clusterIP ?? "") },
      .text(id: Column.externalIP, title: "External IP", minWidth: 90, idealWidth: 130, sortable: false) {
        ServiceLogic.externalIPsText($0)
      },
      ResourceColumn(
        id: Column.ports, title: "Ports", minWidth: 100, idealWidth: 160,
        sortKey: { ServiceLogic.firstPort($0).map { .number(Double($0)) } ?? .none }
      ) { ResourceCells.text($0.ports.map(\.summary).joined(separator: ", ")) },
      .age(id: Column.age),
      ResourceColumn(id: Column.status, title: "Status", minWidth: 60, idealWidth: 90, sortKey: { .text($0.statusText) }) {
        ResourceCells.status($0.statusText, tone: ServiceLogic.statusTone($0))
      },
    ]
  }
}

/// What the list and the details of a service work out from it.
enum ServiceLogic {
  /// The External IP cell: the addresses, else the external name, else a dash.
  static func externalIPsText(_ service: Service) -> String {
    let addresses = service.externalIPs
    if !addresses.isEmpty { return addresses.joined(separator: ", ") }
    if let name = service.spec?.externalName, !name.isEmpty { return name }
    return "-"
  }

  /// The addresses the details list: the external name stands in when there are none.
  static func detailAddresses(_ service: Service) -> [String] {
    var addresses = service.externalIPs
    if addresses.isEmpty, let name = service.spec?.externalName, !name.isEmpty { addresses.append(name) }
    return addresses
  }

  /// The number the Ports column sorts by: the first port.
  static func firstPort(_ service: Service) -> Int? { service.ports.first?.port }

  /// `active` is green and `pending` orange (`service-status-colors`).
  static func statusTone(_ service: Service) -> StatusTone { service.isActive ? .ok : .warning }

  /// The protocol of the link of an external address: https when a port is 443, else http when one is 80.
  static func externalProtocol(_ service: Service) -> String? {
    if service.ports.contains(where: { $0.port == 443 }) { return "https" }
    if service.ports.contains(where: { $0.port == 80 }) { return "http" }
    return nil
  }

  /// A port as the details write it: `http: 30080 → 80/TCP → 8080/TCP` (`ServicePortComponent`).
  static func portText(_ port: ServicePort) -> String {
    let name = port.name.flatMap { $0.isEmpty ? nil : "\($0): " } ?? ""
    let node = port.nodePort.flatMap { $0 == 0 ? nil : "\($0) → " } ?? ""
    let appProtocol = port.appProtocol.flatMap { $0.isEmpty ? nil : "/\($0)" } ?? ""
    let target = port.targetPort.map { "\($0)" } ?? String(port.port)
    return "\(name)\(node)\(port.port)\(appProtocol) → \(target)/\(port.protocolName ?? "TCP")"
  }

  /// The slices of a service: those it owns, in its namespace (`getByOwnerReference`).
  static func endpointSlices(of service: Service, in slices: [EndpointSlice]) -> [EndpointSlice] {
    slices.filter { slice in
      slice.namespace == service.namespace
        && slice.ownerReferences.contains { owner in
          (service.apiVersion.map { $0.isEmpty || owner.apiVersion == $0 } ?? true) && owner.kind == (service.kind ?? "Service")
            && owner.name == service.name
        }
    }
  }
}

/// The details of a service, after its metadata.
struct ServiceDetailsSection: View {
  let service: Service
  let context: ResourceContext
  @State private var slices = WorkloadWatchedObjects<EndpointSlice>()

  var body: some View {
    Group {
      basics
      if service.spec?.type == "LoadBalancer" {
        loadBalancer
      }
      connection
      endpointSlices
      conditions
    }
    .task(id: service.id) {
      await slices.run(store: EndpointSlicesResources.kind.store(in: context.session), session: context.session)
    }
  }

  @ViewBuilder private var basics: some View {
    let spec = service.spec
    Group {
      DetailLabelsRow("Selector", labels: service.selector)
      DetailRow("Type", value: spec?.type)
      DetailRow("Session Affinity", value: spec?.sessionAffinity)
      if let policy = spec?.internalTrafficPolicy, !policy.isEmpty { DetailRow("Internal Traffic Policy", value: policy) }
      if let distribution = spec?.trafficDistribution, !distribution.isEmpty {
        DetailRow("Traffic Distribution", value: distribution)
      }
      DetailLabelsRow("Topology Keys", labels: spec?.topologyKeys ?? [])
      if let publish = spec?.publishNotReadyAddresses {
        DetailRow("Publish Not Ready Address") { BooleanBadge(publish) }
      }
      if let affinity = spec?.sessionAffinityConfig {
        DetailSectionTitle("Session Affinity Config")
        if let clientIP = affinity.clientIP {
          DetailRow(
            "Client IP Timeout",
            value: KubeDuration.format(milliseconds: Double(clientIP.timeoutSeconds ?? 0) * 1000, compact: false))
        }
      }
    }
  }

  @ViewBuilder private var loadBalancer: some View {
    let spec = service.spec
    DetailSectionTitle("Load Balancer")
    if let allocate = spec?.allocateLoadBalancerNodePorts {
      DetailRow("Allocate Load Balancer Node Ports") { BooleanBadge(allocate) }
    }
    if let value = spec?.loadBalancerIP, !value.isEmpty { DetailRow("Load Balancer IP", value: value) }
    if let value = spec?.loadBalancerClass, !value.isEmpty { DetailRow("Load Balancer Class", value: value) }
    if let value = spec?.externalTrafficPolicy, !value.isEmpty { DetailRow("External Traffic Policy", value: value) }
    if let value = spec?.healthCheckNodePort, value != 0 { DetailRow("Health Check Node Port", value: String(value)) }
    ForEach(Array((service.status?.loadBalancer?.ingress ?? []).enumerated()), id: \.offset) { _, address in
      Image(systemName: "list.bullet").imageScale(.small).foregroundStyle(.secondary).padding(.top, 8)
        .accessibilityHidden(true)
      if let value = address.hostname, !value.isEmpty { DetailRow("Hostname", value: value) }
      if let value = address.ip, !value.isEmpty { DetailRow("IP", value: value) }
      if let value = address.ipMode, !value.isEmpty { DetailRow("IP Mode", value: value) }
      if let ports = address.ports {
        DetailRow("Ports") {
          NetworkTable(
            columns: [
              NetworkTableColumn.text("port", "Port", sortKey: { .number(Double($0.port ?? 0)) }) { $0.port.map(String.init) ?? "" },
              NetworkTableColumn.text("protocol", "Protocol", sortKey: { .optional($0.protocolName) }) { $0.protocolName ?? "TCP" },
              NetworkTableColumn.text("error", "Error") { $0.error ?? "" },
            ], rows: ports, defaultSort: ListSortParams(sortBy: "port", orderBy: .asc))
        }
      }
    }
  }

  @ViewBuilder private var connection: some View {
    let spec = service.spec
    DetailSectionTitle("Connection")
    if let value = spec?.clusterIP, !value.isEmpty { DetailRow("Cluster IP", value: value) }
    DetailLabelsRow("Cluster IPs", labels: service.clusterIPs)
    if !service.ipFamilyPolicy.isEmpty { DetailRow("IP family policy", value: service.ipFamilyPolicy) }
    if !service.ipFamilies.isEmpty { DetailRow("IP families", value: service.ipFamilies.joined(separator: ", ")) }
    let addresses = ServiceLogic.detailAddresses(service)
    if !addresses.isEmpty {
      let scheme = ServiceLogic.externalProtocol(service)
      DetailRow("External IPs") {
        VStack(alignment: .leading, spacing: 2) {
          ForEach(addresses, id: \.self) { address in
            if let scheme, let url = URL(string: "\(scheme)://\(address)") {
              Link(address, destination: url)
            } else {
              Text(address)
            }
          }
        }
      }
    }
    if !service.ports.isEmpty {
      DetailRow("Ports") {
        VStack(alignment: .leading, spacing: 6) {
          ForEach(Array(service.ports.enumerated()), id: \.offset) { _, port in
            ServicePortRow(service: service, port: port, context: context)
          }
        }
      }
    }
  }

  @ViewBuilder private var endpointSlices: some View {
    let owned = ServiceLogic.endpointSlices(of: service, in: slices.items)
    if !owned.isEmpty {
      DetailSectionTitle("Endpoint Slices")
      NetworkTable(
        columns: [
          NetworkTableColumn("name", "Name") { slice in
            Button {
              context.showDetails(NetworkText.selfLink(of: slice))
            } label: {
              ResourceCells.text(slice.name).foregroundStyle(.link)
            }
            .buttonStyle(.plain)
          },
          NetworkTableColumn.text("type", "Type") { $0.addressType ?? "" },
          NetworkTableColumn.text("ports", "Ports") { $0.portsString },
          NetworkTableColumn.text("endpoints", "Endpoints") { $0.endpointsString },
        ], rows: owned)
    }
  }

  @ViewBuilder private var conditions: some View {
    if let conditions = service.status?.loadBalancer?.conditions {
      DetailSectionTitle("Conditions")
      ForEach(Array(conditions.enumerated()), id: \.offset) { _, condition in
        Image(systemName: "list.bullet").imageScale(.small).foregroundStyle(.secondary).padding(.top, 8)
          .accessibilityHidden(true)
        DetailRow("Last Transition Time", value: condition.lastTransitionTime)
        DetailRow("Reason", value: condition.reason)
        DetailRow("Status", value: condition.status)
        if !condition.type.isEmpty { DetailRow("Type", value: condition.type) }
        DetailRow("Message", value: condition.message)
      }
    }
  }
}

/// A port of a service and the button that forwards it (`ServicePortComponent`). A service without a
/// selector has nothing to forward to, so its ports are plain text. A click on the port forwards it and
/// opens it in the browser; the button shows the state of the forward.
struct ServicePortRow: View {
  let service: Service
  let port: ServicePort
  let context: ResourceContext

  var body: some View {
    if service.selector.isEmpty {
      Text(ServiceLogic.portText(port))
    } else {
      PortForwardPortRow(
        text: ServiceLogic.portText(port),
        target: PortForwardTarget(
          kind: "service", namespace: service.namespace ?? "", name: service.name, port: port.port,
          portName: port.name),
        context: context, refresh: service.metadata.resourceVersion)
    }
  }
}
