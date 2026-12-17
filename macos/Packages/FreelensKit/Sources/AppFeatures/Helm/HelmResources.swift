/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import SwiftUI

/// The Helm pages of a cluster: the charts at `/helm/charts` and the releases at `/helm/releases`
/// (`HelmChartsRoute` and `HelmReleasesRoute`). The Helm repositories are a preference, in
/// `AppFeatures/Preferences`.
@MainActor
enum HelmResources {
  static var registrations: [ClusterResourceRegistration] {
    [
      .page(HelmRoutes.charts) { context in
        HelmPageHost(context: context) { api in HelmChartsPage(context: context, api: api) }
      },
      .page(HelmRoutes.releases) { context in
        HelmPageHost(context: context) { api in HelmReleasesPage(context: context, api: api) }
      },
    ]
  }
}
