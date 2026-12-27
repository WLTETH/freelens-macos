/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import DesignSystem
import Foundation
import KubeKit
import SwiftUI

/// The cron jobs list at `/cronjobs`, their details and their menu (`CronJobs`, `CronJobDetails`
/// and `CronJobMenu` of the Electron app).
@MainActor
enum CronJobsResources {
  static let path = "/cronjobs"

  static var registrations: [ClusterResourceRegistration] { [.list(path, list)] }

  enum Column {
    static let name = "name"
    static let namespace = "namespace"
    static let schedule = "schedule"
    static let timezone = "timezone"
    static let resumed = "resumed"
    static let active = "active"
    static let lastSchedule = "last-schedule"
    static let age = "age"
  }

  static var kind: ResourceKind<CronJob> {
    ResourceKind(
      CronJob.self,
      details: { cronJob, context in AnyView(CronJobDetailsSection(cronJob: cronJob, context: context)) },
      menuItems: { cronJob, context in
        [
          WorkloadMenus.trigger(cronJob, context: context),
          WorkloadMenus.suspendOrResume(
            cronJob, isSuspended: cronJob.isSuspended ?? false, kindName: "CronJob", context: context),
        ]
      })
  }

  static var list: ResourceList<CronJob> {
    ResourceList(
      kind: kind, title: "Cron Jobs", tableId: "workload_cronjobs",
      searchFilters: [{ $0.searchFields }, { [$0.schedule] }], isConfigurable: true,
      info: { context in AnyView(WorkloadJobsWatcher(context: context)) }, columns: columns)
  }

  static func columns(_ context: ResourceContext) -> [ResourceColumn<CronJob>] {
    let jobs = WorkloadJobsCache.shared.objects(for: context.session).items
    return [
      .text(id: Column.name, title: "Name", minWidth: 120, idealWidth: 240) { $0.name },
      .namespace(context: context),
      ResourceColumn(id: Column.schedule, title: "Schedule", minWidth: 80, idealWidth: 120) { cronJob in
        ResourceCells.text(WorkloadLogic.scheduleText(of: cronJob)).help(WorkloadLogic.scheduleDescription(of: cronJob))
      },
      ResourceColumn(
        id: Column.timezone, title: "Timezone", minWidth: 60, idealWidth: 100,
        sortKey: { .text($0.spec?.timeZone ?? "") }
      ) { ResourceCells.text($0.spec?.timeZone ?? "") },
      ResourceColumn(
        id: Column.resumed, title: "Resumed", minWidth: 60, idealWidth: 80,
        sortKey: { .text(String(!($0.isSuspended ?? false))) }
      ) { BooleanBadge(!($0.isSuspended ?? false)) },
      ResourceColumn(
        id: Column.active, title: "Active", minWidth: 50, idealWidth: 70,
        sortKey: { .number(Double(WorkloadLogic.activeJobs(of: $0, in: jobs))) }
      ) { Text(String(WorkloadLogic.activeJobs(of: $0, in: jobs))) },
      ResourceColumn(
        id: Column.lastSchedule, title: "Last schedule", minWidth: 80, idealWidth: 100,
        sortKey: { .number(WorkloadLogic.lastScheduleSortKey(of: $0)) }
      ) { cronJob in
        ResourceCells.text(WorkloadLogic.lastScheduleText(of: cronJob))
          .help(cronJob.status?.lastScheduleTime.map { ResourceDates.locale($0) } ?? "")
      },
      .age(id: Column.age),
    ]
  }
}

/// The details of a cron job, after its metadata (`CronJobDetails`).
struct CronJobDetailsSection: View {
  let cronJob: CronJob
  let context: ResourceContext
  @State private var jobs = WorkloadWatchedObjects<Job>()

  var body: some View {
    let spec = cronJob.spec
    let template = spec?.jobTemplate?.spec
    let children = WorkloadLogic.jobsByStart(of: cronJob, in: jobs.items)
    Group {
      DetailRow("Schedule", value: WorkloadLogic.scheduleDescription(of: cronJob))
      DetailRow("Timezone", value: spec?.timeZone)
      if let deadline = spec?.startingDeadlineSeconds, deadline != 0 {
        DetailRow("Starting Deadline Seconds", value: KubeDuration.format(milliseconds: Double(deadline) * 1000))
      }
      if let policy = spec?.concurrencyPolicy, !policy.isEmpty { DetailRow("Concurrency Policy", value: policy) }
      DetailRow("Resumed") { BooleanBadge(!(cronJob.isSuspended ?? false)) }
      if let limit = spec?.successfulJobsHistoryLimit, limit != 0 {
        DetailRow("Successful Jobs History Limit", value: String(limit))
      }
      if let limit = spec?.failedJobsHistoryLimit, limit != 0 {
        DetailRow("Failed Jobs History Limit", value: String(limit))
      }
      if let time = cronJob.status?.lastScheduleTime {
        DetailRow("Last Schedule") { ResourceTimestampText(timestamp: time) }
      }
      if let time = cronJob.status?.lastSuccessfulTime {
        DetailRow("Last Successful Run") { ResourceTimestampText(timestamp: time) }
      }
      DetailRow("Active", value: String(WorkloadLogic.activeJobs(of: cronJob, in: jobs.items)))
      if spec?.jobTemplate != nil {
        DetailSectionTitle("Template")
        DetailRow("Parallelism", value: cronJob.jobParallelism.map(String.init))
        DetailRow("Completions", value: String(cronJob.jobDesiredCompletions))
        if let mode = template?.completionMode, !mode.isEmpty { DetailRow("Completion Mode", value: mode) }
        DetailRow("Resumed") { BooleanBadge(!(template?.suspend ?? false)) }
        if let limit = template?.backoffLimit { DetailRow("Backoff Limit", value: String(limit)) }
        if let ttl = template?.ttlSecondsAfterFinished {
          DetailRow("TTL Seconds After Finished", value: KubeDuration.format(milliseconds: Double(ttl) * 1000))
        }
        if let deadline = template?.activeDeadlineSeconds, deadline != 0 {
          DetailRow("Active Deadline Seconds", value: KubeDuration.format(milliseconds: Double(deadline) * 1000))
        }
      }
      if !children.isEmpty {
        DetailSectionTitle("Jobs")
        ForEach(children, id: \.id) { job in
          CronJobChildJob(job: job, context: context)
        }
      }
    }
    .task(id: cronJob.id) {
      await jobs.run(store: JobsResources.kind.store(in: context.session), session: context.session)
    }
  }
}

/// One job of a cron job in its details.
private struct CronJobChildJob: View {
  let job: Job
  let context: ResourceContext

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      HStack(spacing: 6) {
        Image(systemName: "list.bullet").imageScale(.small).accessibilityHidden(true)
        ResourceCells.link(
          job.name, to: context.link(kind: "Job", apiVersion: "batch/v1", name: job.name, namespace: job.namespace),
          context: context)
      }
      .padding(.top, 8)
      DetailRow("Condition") {
        if let condition = job.condition { Badge(condition.type) }
      }
      DetailLabelsRow("Selector", labels: job.selectors)
      DetailRow("Start Time") {
        if let start = job.status?.startTime { ResourceTimestampText(timestamp: start) }
      }
      DetailRow("Duration", value: WorkloadLogic.durationText(of: job))
    }
  }
}

/// The jobs of the session for the Active column, which counts the jobs of each cron job. The
/// column reads them synchronously, so one object keeps them per cluster while a cron job page
/// shows.
@MainActor
final class WorkloadJobsCache {
  static let shared = WorkloadJobsCache()
  private struct Entry {
    weak var session: ClusterSession?
    let objects: WorkloadWatchedObjects<Job>
  }

  private var caches: [ObjectIdentifier: Entry] = [:]

  /// The jobs of a session. An entry of a session that has ended is dropped, so that a new session
  /// at the same address never reads the jobs of the old one.
  func objects(for session: ClusterSession) -> WorkloadWatchedObjects<Job> {
    caches = caches.filter { $0.value.session != nil }
    let key = ObjectIdentifier(session)
    if let entry = caches[key], entry.session === session { return entry.objects }
    let objects = WorkloadWatchedObjects<Job>()
    caches[key] = Entry(session: session, objects: objects)
    return objects
  }

  var count: Int { caches.values.filter { $0.session != nil }.count }
}

/// Keeps the job store of the session loaded while the cron jobs list shows. It has no content.
struct WorkloadJobsWatcher: View {
  let context: ResourceContext

  var body: some View {
    Color.clear
      .frame(width: 0, height: 0)
      .accessibilityHidden(true)
      .task(id: context.clusterId) {
        let session = context.session
        await WorkloadJobsCache.shared.objects(for: session).run(
          store: JobsResources.kind.store(in: session), session: session)
      }
  }
}
