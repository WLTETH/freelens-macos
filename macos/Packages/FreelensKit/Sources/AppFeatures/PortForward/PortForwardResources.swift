/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

/// The Port Forwarding page of the Network section. The forwards run in the sidecar; the buttons of the
/// ports of pods and services, which start them, are in the details of those kinds.
@MainActor
enum PortForwardResources {
  static var registrations: [ClusterResourceRegistration] {
    [
      .page(PortForwardService.pagePath) { context in
        PortForwardsPage(context: context)
      }
    ]
  }
}
