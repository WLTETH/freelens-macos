/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import DesignSystem
import Foundation
import KubeKit
import SwiftUI

/// The ingresses list at `/ingresses` and the details of an ingress (`Ingresses` and `IngressDetails`
/// of the Electron app). The metrics charts of an ingress belong to the metrics task.
@MainActor
enum IngressesResources {
  static let path = "/ingresses"

  static var registrations: [ClusterResourceRegistration] { [.list(path, list)] }

  enum Column {
    static let name = "name"
    static let namespace = "namespace"
    static let ingressClass = "ingress-class"
    static let loadBalancers = "load-balancers"
    static let rules = "rules"
    static let age = "age"
  }

  /// The routes the list shows before it folds the rest into "N more...".
  static let visibleRoutes = 1

  static var kind: ResourceKind<Ingress> {
    ResourceKind(
      Ingress.self,
      details: { ingress, context in AnyView(IngressDetailsSection(ingress: ingress, context: context)) })
  }

  static var list: ResourceList<Ingress> {
    ResourceList(
      kind: kind, title: "Ingresses", tableId: "network_ingresses",
      searchFilters: [{ $0.searchFields }, { [$0.ports] }, { [$0.ingressClassName ?? ""] }], isConfigurable: true,
      columns: columns)
  }

  static func columns(_ context: ResourceContext) -> [ResourceColumn<Ingress>] {
    [
      .text(id: Column.name, title: "Name", minWidth: 120, idealWidth: 240) { $0.name },
      .namespace(context: context),
      .text(id: Column.ingressClass, title: "Class", minWidth: 80, idealWidth: 120) { $0.ingressClassName ?? "" },
      ResourceColumn(id: Column.loadBalancers, title: "LoadBalancers", minWidth: 100, idealWidth: 160) { ingress in
        let all = IngressLogic.loadBalancersText(ingress.loadBalancers, max: 20)
        Text(IngressLogic.loadBalancersText(ingress.loadBalancers, max: 1)).lineLimit(1).truncationMode(.tail)
          .help(all)
      },
      ResourceColumn(id: Column.rules, title: "Rules", minWidth: 200, idealWidth: 360) { ingress in
        IngressRulesCell(ingress: ingress)
      },
      .age(id: Column.age),
    ]
  }
}

/// What the list and the details of an ingress work out from it.
enum IngressLogic {
  /// `showLoadBalancers`: the first `max` addresses, then `+N` for the rest.
  static func loadBalancersText(_ addresses: [String], max: Int) -> String {
    addresses.prefix(max).joined(separator: ", ") + (addresses.count > max ? " +\(addresses.count - max)" : "")
  }

  /// One path of one rule of an ingress (`ComputedIngressRoute`).
  struct Route: Equatable {
    var displayAsLink: Bool
    var pathname: String
    var url: String
    var service: String
  }

  /// `computeRouteDeclarations`: every path of every rule.
  static func routes(of ingress: Ingress) -> [Route] {
    ingress.rules.flatMap { routes(of: ingress, rule: $0) }
  }

  /// The route lines of a tooltip: `url ⇢ service`, then "N more..." for the rest.
  static func routeLines(_ routes: [Route], max: Int) -> [String] {
    routes.prefix(max).map { "\($0.url) ⇢ \($0.service)" } + (routes.count > max ? ["\(routes.count - max) more..."] : [])
  }

  /// `computeRuleDeclarations`: the paths of one rule.
  static func routes(of ingress: Ingress, rule: IngressRule) -> [Route] {
    let host = rule.host ?? "*"
    let scheme = (ingress.spec?.tls ?? []).isEmpty ? "http" : "https"
    return (rule.http?.paths ?? []).map { path in
      let pathname = path.path ?? "/"
      return Route(
        displayAsLink: !host.contains("*"), pathname: pathname, url: "\(scheme)://\(host)\(pathname)",
        service: path.backend.map(\.serviceNamePort) ?? "<unknown>")
    }
  }
}

/// The Rules cell: the first route as a link when its host has no wildcard, and "N more...".
struct IngressRulesCell: View {
  let ingress: Ingress

  var body: some View {
    let routes = IngressLogic.routes(of: ingress)
    VStack(alignment: .leading, spacing: 2) {
      ForEach(Array(routes.prefix(IngressesResources.visibleRoutes).enumerated()), id: \.offset) { _, route in
        HStack(spacing: 0) {
          if route.displayAsLink, let url = URL(string: route.url) {
            Link(route.url, destination: url)
          } else {
            Text(route.url)
          }
          Text(" ⇢ \(route.service)")
        }
        .lineLimit(1)
        .truncationMode(.tail)
      }
      if routes.count > IngressesResources.visibleRoutes {
        Text("\(routes.count - IngressesResources.visibleRoutes) more...")
      }
    }
    .help(IngressLogic.routeLines(routes, max: 20).joined(separator: "\n"))
  }
}

/// The details of an ingress, after its metadata.
struct IngressDetailsSection: View {
  let ingress: Ingress
  let context: ResourceContext

  var body: some View {
    Group {
      if let name = ingress.ingressClassName, !name.isEmpty {
        DetailRow("Class") {
          if ingress.spec?.ingressClassName != nil {
            ResourceCells.link(
              name,
              to: context.link(kind: "IngressClass", apiVersion: "networking.k8s.io/v1", name: name), context: context)
          } else {
            Text(name)
          }
        }
      }
      DetailRow("Ports", value: ingress.ports)
      if let tls = ingress.spec?.tls {
        DetailRow("TLS") {
          VStack(alignment: .leading, spacing: 2) {
            ForEach(Array(tls.enumerated()), id: \.offset) { _, entry in Text(entry.secretName ?? "") }
          }
        }
      }
      if let port = ingress.serviceNamePort { DetailRow("Service", value: "\(port.serviceName):\(port.servicePort)") }
    }
    DetailSectionTitle("Rules")
    ForEach(Array(ingress.rules.enumerated()), id: \.offset) { _, rule in
      IngressRuleView(ingress: ingress, rule: rule)
    }
    DetailSectionTitle("Load-Balancer Ingress Points")
    let points = ingress.status?.loadBalancer?.ingress ?? []
    if !points.isEmpty {
      NetworkTable(
        columns: [
          NetworkTableColumn.text("name", "Hostname") { NetworkText.orDash($0.hostname) },
          NetworkTableColumn.text("ingresspoints", "IP") { NetworkText.orDash($0.ip) },
        ], rows: points)
    }
  }
}

/// One rule of an ingress: its host and the table of its paths.
struct IngressRuleView: View {
  let ingress: Ingress
  let rule: IngressRule

  var body: some View {
    VStack(alignment: .leading, spacing: 4) {
      if let host = rule.host, !host.isEmpty {
        Text("Host: \(host)").fontWeight(.semibold).padding(.top, 8)
      }
      if rule.http != nil {
        NetworkTable(
          columns: [
            NetworkTableColumn.text("path", "Path") { $0.pathname },
            NetworkTableColumn("link", "Link") { route in
              if route.displayAsLink, let url = URL(string: route.url) {
                Link(route.url, destination: url).lineLimit(1).truncationMode(.tail)
              } else {
                ResourceCells.text(route.url)
              }
            },
            NetworkTableColumn.text("backends", "Backends") { $0.service },
          ], rows: IngressLogic.routes(of: ingress, rule: rule))
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
  }
}

// MARK: Ingress classes

/// The ingress classes list at `/ingress-classes` and the details of a class (`IngressClasses`,
/// `IngressClassDetails` and `IngressClassMenu` of the Electron app).
@MainActor
enum IngressClassesResources {
  static let path = "/ingress-classes"

  static var registrations: [ClusterResourceRegistration] { [.list(path, list)] }

  enum Column {
    static let name = "name"
    static let controller = "controller"
    static let apiGroup = "apiGroup"
    static let scope = "scope"
    static let kind = "kind"
    static let age = "age"
  }

  static var kind: ResourceKind<IngressClass> {
    ResourceKind(
      IngressClass.self,
      details: { ingressClass, context in
        AnyView(IngressClassDetailsSection(ingressClass: ingressClass, context: context))
      },
      menuItems: { ingressClass, context in [setDefault(ingressClass, context: context)] })
  }

  static var list: ResourceList<IngressClass> {
    ResourceList(
      kind: kind, title: "Ingress Classes", tableId: "network_ingress_classess",
      searchFilters: [
        { $0.searchFields }, { [$0.controller] }, { [$0.spec?.parameters?.apiGroup ?? ""] },
        { [$0.spec?.parameters?.scope ?? ""] }, { [$0.spec?.parameters?.kind ?? ""] },
      ], isConfigurable: true, columns: columns)
  }

  /// The Name column sorts by the name of the class. The Electron list sorts it by the name of the
  /// parameters (`getCtrlName()`), which is a slip.
  static func columns(_ context: ResourceContext) -> [ResourceColumn<IngressClass>] {
    [
      ResourceColumn(id: Column.name, title: "Name", minWidth: 120, idealWidth: 240, sortKey: { .text($0.name) }) {
        ingressClass in
        HStack(spacing: 4) {
          ResourceCells.text(ingressClass.name)
          if ingressClass.isDefault {
            Image(systemName: "star.fill").imageScale(.small).foregroundStyle(.secondary)
              .help("Is default class for ingresses (when not specified)")
              .accessibilityLabel("Default class")
          }
        }
      },
      ResourceColumn(
        id: Column.controller, title: "Controller", minWidth: 120, idealWidth: 220,
        sortKey: { .text($0.controller) }
      ) { ResourceCells.text($0.controller) },
      parameter(Column.apiGroup, "API Group") { $0.apiGroup },
      parameter(Column.scope, "Scope") { $0.scope },
      parameter(Column.kind, "Kind") { $0.kind },
      .age(id: Column.age),
    ]
  }

  private static func parameter(
    _ id: String, _ title: String, value: @escaping @Sendable (IngressClassSpec.Parameters) -> String?
  ) -> ResourceColumn<IngressClass> {
    ResourceColumn(
      id: id, title: title, minWidth: 80, idealWidth: 140, sortKey: { .optional($0.spec?.parameters.flatMap(value)) }
    ) { ResourceCells.text($0.spec?.parameters.flatMap(value) ?? "") }
  }

  /// `ingressClassSetDefaultInjectable`: the other default classes lose the mark, then this one gets it.
  static func setDefault(_ ingressClass: IngressClass, context: ResourceContext) -> ObjectMenuItem {
    ObjectMenuItem(id: "ingress-class-set-default", title: "Set as default", systemImage: "star") {
      context.hideDetails()
      Task {
        do {
          let items = await kind.store(in: context.session).snapshot.items
          try await IngressClassActions.setDefault(ingressClass, among: items, client: context.session.client)
        } catch {
          context.resources.notifications?.showError(ResourceErrors.message(error))
        }
      }
    }
  }
}

enum IngressClassActions {
  /// The patch that marks a class as the default or not. Only the annotation goes over the wire, so
  /// every other field of the class stays as the cluster has it.
  static func defaultPatch(_ isDefault: Bool) -> Data {
    let body: [String: Any] = [
      "metadata": ["annotations": [IngressClass.isDefaultAnnotation: String(isDefault)]]
    ]
    return (try? JSONSerialization.data(withJSONObject: body, options: [.sortedKeys])) ?? Data("{}".utf8)
  }

  static func setDefault(_ current: IngressClass, among items: [IngressClass], client: KubeClient) async throws {
    for other in items where other.isDefault && other.name != current.name {
      _ = try await client.patch(
        IngressClass.self, resource: IngressClass.resource, name: other.name, body: defaultPatch(false),
        strategy: .strategic)
    }
    _ = try await client.patch(
      IngressClass.self, resource: IngressClass.resource, name: current.name, body: defaultPatch(true),
      strategy: .strategic)
  }
}

/// The controller and the parameters of a class, after its metadata.
struct IngressClassDetailsSection: View {
  let ingressClass: IngressClass
  let context: ResourceContext

  var body: some View {
    DetailRow("Controller") { Badge(ingressClass.controller) }
    if let parameters = ingressClass.spec?.parameters {
      DetailSectionTitle("Parameters")
      DetailRow("Name") {
        let link = context.link(
          kind: parameters.kind, apiVersion: nil, name: parameters.name, namespace: parameters.namespace)
        ResourceCells.link(parameters.name ?? "", to: link, context: context)
      }
      if let namespace = parameters.namespace, !namespace.isEmpty { DetailRow("Namespace", value: namespace) }
      DetailRow("Scope", value: parameters.scope)
      DetailRow("Kind", value: parameters.kind)
      DetailRow("API Group", value: parameters.apiGroup)
    }
  }
}
