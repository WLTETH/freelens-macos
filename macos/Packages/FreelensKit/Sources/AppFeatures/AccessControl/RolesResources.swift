/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import DesignSystem
import Foundation
import KubeKit
import SwiftUI

/// The rules of a role or a cluster role as the details list them (`RoleDetails`, `ClusterRoleDetails`).
enum RoleRulesLogic {
  struct Rule: Equatable {
    var name: String
    var value: String
  }

  /// The rows of a rule, in this order, for the fields it has: an empty API group shows as `''`.
  static func rows(_ rule: PolicyRule) -> [Rule] {
    var rows: [Rule] = []
    if let resources = rule.resources { rows.append(Rule(name: "Resources", value: resources.joined(separator: ", "))) }
    if let verbs = rule.verbs { rows.append(Rule(name: "Verbs", value: verbs.joined(separator: ", "))) }
    if let groups = rule.apiGroups {
      rows.append(
        Rule(name: "Api Groups", value: groups.map { $0.isEmpty ? "'\($0)'" : $0 }.joined(separator: ", ")))
    }
    if let names = rule.resourceNames {
      rows.append(Rule(name: "Resource Names", value: names.joined(separator: ", ")))
    }
    return rows
  }
}

/// The Rules title and the rules of a role.
struct RoleRulesSection: View {
  let rules: [PolicyRule]

  var body: some View {
    DetailSectionTitle("Rules")
    ForEach(Array(rules.enumerated()), id: \.offset) { _, rule in
      VStack(spacing: 0) {
        ForEach(Array(RoleRulesLogic.rows(rule).enumerated()), id: \.offset) { _, row in
          DetailRow(row.name, value: row.value)
        }
      }
      .padding(.bottom, 8)
    }
  }
}

/// The roles of a cluster: the list at `/roles` (`Roles`) and the details of a role (`RoleDetails`).
@MainActor
enum RolesResources {
  static let path = "/roles"

  static var registrations: [ClusterResourceRegistration] {
    [.list(path, list)]
  }

  enum Column {
    static let name = "name"
    static let namespace = "namespace"
    static let age = "age"
  }

  static var kind: ResourceKind<Role> {
    ResourceKind(Role.self, details: { role, _ in AnyView(RoleRulesSection(rules: role.rules ?? [])) })
  }

  static var list: ResourceList<Role> {
    ResourceList(
      kind: kind, title: "Roles", tableId: "access_roles",
      add: ResourceAdd(help: "Create new Role") { context, close in
        AnyView(
          AccessNamedObjectDialog(
            title: "Create Role", nameLabel: "Role Name", namePrompt: "Name", isNamespaced: true,
            create: { model in
              await model.create(
                Role.self, namespaced: true, fallback: "Unknown error occurred while creating role", context: context)
            }, context: context, close: close))
      },
      isConfigurable: true, columns: columns)
  }

  static func columns(_ context: ResourceContext) -> [ResourceColumn<Role>] {
    [
      .text(id: Column.name, title: "Name", minWidth: 120, idealWidth: 240) { $0.name },
      .namespace(context: context),
      .age(id: Column.age),
    ]
  }
}

/// The cluster roles: the list at `/cluster-roles` (`ClusterRoles`) and the details of a cluster role.
@MainActor
enum ClusterRolesResources {
  static let path = "/cluster-roles"

  static var registrations: [ClusterResourceRegistration] {
    [.list(path, list)]
  }

  static var kind: ResourceKind<ClusterRole> {
    ResourceKind(
      ClusterRole.self, details: { role, _ in AnyView(RoleRulesSection(rules: role.rules ?? [])) })
  }

  static var list: ResourceList<ClusterRole> {
    ResourceList(
      kind: kind, title: "Cluster Roles", tableId: "access_cluster_roles",
      add: ResourceAdd(help: "Create new ClusterRole") { context, close in
        AnyView(
          AccessNamedObjectDialog(
            title: "Create ClusterRole", nameLabel: "ClusterRole Name", namePrompt: "Name", isNamespaced: false,
            create: { model in
              await model.create(
                ClusterRole.self, namespaced: false, fallback: "Unknown error occurred while creating the role",
                context: context)
            }, context: context, close: close))
      },
      isConfigurable: true, columns: columns)
  }

  static func columns(_ context: ResourceContext) -> [ResourceColumn<ClusterRole>] {
    [
      .text(id: "name", title: "Name", minWidth: 120, idealWidth: 240) { $0.name },
      .age(id: "age"),
    ]
  }
}
