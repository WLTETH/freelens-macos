/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import DesignSystem
import Foundation
import KubeKit
import SwiftUI

/// The jobs list at `/jobs`, their details and their menu (`Jobs`, `JobDetails` and `JobMenu` of
/// the Electron app).
@MainActor
enum JobsResources {
  static let path = "/jobs"

  static var registrations: [ClusterResourceRegistration] { [.list(path, list)] }

  enum Column {
    static let name = "name"
    static let namespace = "namespace"
    static let resumed = "resumed"
    static let status = "status"
    static let succeeded = "succeeded"
    static let completions = "completions"
    static let parallelism = "parallelism"
    static let duration = "duration"
    static let age = "age"
  }

  static var kind: ResourceKind<Job> {
    ResourceKind(
      Job.self,
      details: { job, context in AnyView(JobDetailsSection(job: job, context: context)) },
      menuItems: { job, context in
        [
          WorkloadMenus.logs(job, context: context),
          WorkloadMenus.suspendOrResume(job, isSuspended: job.isSuspended ?? false, kindName: "Job", context: context),
        ].compactMap { $0 }
      })
  }

  static var list: ResourceList<Job> {
    ResourceList(kind: kind, title: "Jobs", tableId: "workload_jobs", isConfigurable: true, columns: columns)
  }

  static func columns(_ context: ResourceContext) -> [ResourceColumn<Job>] {
    [
      .text(id: Column.name, title: "Name", minWidth: 120, idealWidth: 240) { $0.name },
      .namespace(context: context),
      ResourceColumn(
        id: Column.resumed, title: "Resumed", minWidth: 60, idealWidth: 80,
        sortKey: { .text(String(!($0.isSuspended ?? false))) }
      ) { BooleanBadge(!($0.isSuspended ?? false)) },
      ResourceColumn(
        id: Column.status, title: "Status", minWidth: 80, idealWidth: 100,
        sortKey: { .text(WorkloadLogic.statusText(of: $0)) }
      ) { job in
        Badge(WorkloadLogic.statusText(of: job), isExpandable: false, tone: WorkloadLogic.statusTone(of: job))
          .help(WorkloadLogic.statusText(of: job))
      },
      ResourceColumn(
        id: Column.succeeded, title: "Succeeded", minWidth: 60, idealWidth: 80,
        sortKey: { .number(Double($0.completions)) }
      ) { Text(String($0.completions)) },
      ResourceColumn(
        id: Column.completions, title: "Completions", minWidth: 60, idealWidth: 90,
        sortKey: { .number(Double($0.desiredCompletions)) }
      ) { Text(String($0.desiredCompletions)) },
      ResourceColumn(
        id: Column.parallelism, title: "Parallelism", minWidth: 60, idealWidth: 90,
        sortKey: { $0.parallelism.map { .number(Double($0)) } ?? .none }
      ) { Text($0.parallelism.map(String.init) ?? "") },
      ResourceColumn(
        id: Column.duration, title: "Duration", minWidth: 60, idealWidth: 80, sortKey: { .number($0.duration()) }
      ) { job in
        ResourceCells.text(WorkloadLogic.durationText(of: job)).help(durationTooltip(job))
      },
      .age(id: Column.age),
    ]
  }

  /// The tooltip of the duration: when the job started and, once done, when it completed.
  static func durationTooltip(_ job: Job, now: Date = Date()) -> String {
    guard let start = job.status?.startTime else { return "" }
    guard let completion = job.status?.completionTime else { return "Start time: \(start)" }
    return "Start time: \(ResourceTimestampText.text(start, now: now))\n"
      + "Completion time: \(ResourceTimestampText.text(completion, now: now))"
  }
}

/// The details of a job, after its metadata (`JobDetails`).
struct JobDetailsSection: View {
  let job: Job
  let context: ResourceContext

  var body: some View {
    let spec = job.spec
    let status = job.status
    DetailLabelsRow("Selector", labels: job.selectors)
    DetailLabelsRow("Node Selector", labels: job.nodeSelectors)
    DetailRow("Status") {
      Badge(WorkloadLogic.statusText(of: job), isExpandable: false, tone: WorkloadLogic.statusTone(of: job))
    }
    DetailRow("Parallelism", value: job.parallelism.map(String.init))
    DetailRow("Completions", value: String(job.desiredCompletions))
    if let mode = spec?.completionMode, !mode.isEmpty { DetailRow("Completion Mode", value: mode) }
    DetailRow("Resumed") { BooleanBadge(!(job.isSuspended ?? false)) }
    if let limit = spec?.backoffLimit { DetailRow("Backoff Limit", value: String(limit)) }
    if let ttl = spec?.ttlSecondsAfterFinished {
      DetailRow("TTL Seconds After Finished", value: KubeDuration.format(milliseconds: Double(ttl) * 1000))
    }
    if let start = status?.startTime {
      DetailRow("Start Time") { ResourceTimestampText(timestamp: start) }
    }
    if let completion = status?.completionTime {
      DetailRow("Completed At") { ResourceTimestampText(timestamp: completion) }
    }
    if status?.startTime != nil, status?.completionTime != nil {
      DetailRow("Duration", value: WorkloadLogic.durationText(of: job))
    }
    if let deadline = spec?.activeDeadlineSeconds, deadline != 0 {
      DetailRow("Active Deadline Seconds", value: KubeDuration.format(milliseconds: Double(deadline) * 1000))
    }
    DetailRow("Pods Statuses", value: WorkloadLogic.podStatusesText(of: job))
    if let indexes = status?.completedIndexes, !indexes.isEmpty {
      DetailRow("Completed Indexes", value: indexes)
    }
    WorkloadTolerationsRow(tolerations: job.tolerations)
    WorkloadAffinitiesRow(template: spec?.template)
    WorkloadChildPods(context: context, id: job.id, select: { WorkloadLogic.pods(ownedBy: job.id, in: $0) }) {
      pods, isLoaded in
      WorkloadPodStatusRow(pods: pods)
      WorkloadConditionsRow(conditions: job.conditions)
      WorkloadPodsSection(pods: pods, isLoaded: isLoaded, context: context, ownerKind: "Job")
    }
  }
}
