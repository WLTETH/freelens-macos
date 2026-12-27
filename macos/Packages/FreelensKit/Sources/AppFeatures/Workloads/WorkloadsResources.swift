/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation

/// The workload pages other than the pods: the overview at `/workloads`, then deployments, daemon
/// sets, stateful sets, replica sets, replication controllers, jobs and cron jobs. This is the one
/// line `ClusterResourcePages` needs for them.
@MainActor
enum WorkloadsResources {
  static let overviewPath = "/workloads"

  static var registrations: [ClusterResourceRegistration] {
    [.page(overviewPath) { context in WorkloadsOverviewPage(context: context) }]
      + DeploymentsResources.registrations + DaemonSetsResources.registrations
      + StatefulSetsResources.registrations + ReplicaSetsResources.registrations
      + ReplicationControllersResources.registrations + JobsResources.registrations
      + CronJobsResources.registrations
  }
}
