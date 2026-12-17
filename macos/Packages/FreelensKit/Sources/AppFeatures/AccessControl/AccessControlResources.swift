/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

/// The pages and kinds of the Access Control section of the sidebar: service accounts, cluster roles,
/// roles, their bindings and pod security policies.
@MainActor
enum AccessControlResources {
  static var registrations: [ClusterResourceRegistration] {
    [
      ServiceAccountsResources.registrations,
      ClusterRolesResources.registrations,
      RolesResources.registrations,
      ClusterRoleBindingsResources.registrations,
      RoleBindingsResources.registrations,
      PodSecurityPoliciesResources.registrations,
    ].flatMap { $0 }
  }
}
