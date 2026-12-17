/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

/// The pages and kinds of every feature in the frame of a cluster. A feature adds one line here: its
/// list of registrations. See `README.md` in this folder.
@MainActor
enum ClusterResourcePages {
  static var all: [[ClusterResourceRegistration]] {
    [
      EventsResources.registrations,
      ConfigResources.registrations,
      PodsResources.registrations,
      WorkloadsResources.registrations,
      NetworkResources.registrations,
      PortForwardResources.registrations,
      StorageResources.registrations,
      NamespacesResources.registrations,
      NodesResources.registrations,
      AccessControlResources.registrations,
      CustomResourcesResources.registrations,
      HelmResources.registrations,
    ]
  }
}
