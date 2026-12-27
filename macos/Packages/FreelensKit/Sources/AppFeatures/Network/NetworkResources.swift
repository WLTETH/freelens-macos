/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

/// The pages and kinds of the Network section of the sidebar, from services to network policies.
/// Port forwarding is its own page.
@MainActor
enum NetworkResources {
  static var registrations: [ClusterResourceRegistration] {
    [
      ServicesResources.registrations,
      EndpointsResources.registrations,
      EndpointSlicesResources.registrations,
      IngressesResources.registrations,
      IngressClassesResources.registrations,
      NetworkPoliciesResources.registrations,
    ].flatMap { $0 }
  }
}
