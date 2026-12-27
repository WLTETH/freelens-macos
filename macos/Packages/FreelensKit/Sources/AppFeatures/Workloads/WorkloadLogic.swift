/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import DesignSystem
import Foundation
import KubeKit

/// What the pods of a workload are doing, as the stores of the Electron app count it
/// (`getStatuses`).
enum WorkloadPodRollup: String, Sendable, Equatable {
  case running
  case failed
  case pending
}

/// The rules of the workload pages that do not need a view: which pods belong to a workload, how
/// workloads are counted, the status of a job and the bodies of the patches the menus send.
enum WorkloadLogic {
  // MARK: Pods of a workload

  /// `getPodsByOwnerId`: the pods that name the workload as an owner.
  static func pods(ownedBy id: String, in pods: [Pod]) -> [Pod] {
    pods.filter { pod in pod.ownerReferences.contains { $0.uid == id } }
  }

  /// `getChildPods` of the deployment store: the pods of its namespace that carry every label of its
  /// pod template.
  static func pods(of deployment: Deployment, in pods: [Pod]) -> [Pod] {
    let template = deployment.spec?.template?.metadata?.labels ?? [:]
    return pods.filter { pod in
      pod.namespace == deployment.namespace && template.allSatisfy { pod.labels[$0.key] == $0.value }
    }
  }

  /// `countBy(pods.map(getStatus))`: the count of each status, in the order the statuses first show.
  static func statusCounts(of pods: [Pod]) -> [(status: String, count: Int)] {
    var counts: [(status: String, count: Int)] = []
    for pod in pods {
      let status = pod.phase.rawValue
      if let index = counts.firstIndex(where: { $0.status == status }) {
        counts[index].count += 1
      } else {
        counts.append((status, 1))
      }
    }
    return counts
  }

  /// The status of a workload for the overview: failed when a pod failed, else pending when one is
  /// pending, else running.
  static func rollup(of pods: [Pod]) -> WorkloadPodRollup {
    let phases = Set(pods.map(\.phase))
    if phases.contains(.failed) { return .failed }
    if phases.contains(.pending) { return .pending }
    return .running
  }

  // MARK: Jobs

  /// `getJobsByOwner`: the jobs of the namespace that name the cron job, by kind and name, in store
  /// order.
  static func jobs(of cronJob: CronJob, in jobs: [Job]) -> [Job] {
    jobs.filter { job in
      job.namespace == cronJob.namespace
        && job.ownerReferences.contains {
          $0.kind == (cronJob.kind ?? CronJob.resource.kind) && $0.name == cronJob.name
        }
    }
  }

  /// `getActiveJobsNum`: the jobs of the cron job that have no condition yet.
  static func activeJobs(of cronJob: CronJob, in jobs: [Job]) -> Int {
    Self.jobs(of: cronJob, in: jobs).filter { $0.condition == nil }.count
  }

  /// The jobs of a cron job, the latest start first (`CronJobDetails`).
  static func jobsByStart(of cronJob: CronJob, in jobs: [Job]) -> [Job] {
    func start(_ job: Job) -> Double {
      job.status?.startTime.flatMap(ResourceSort.milliseconds) ?? 0
    }
    return Self.jobs(of: cronJob, in: jobs).enumerated().sorted { left, right in
      start(left.element) == start(right.element)
        ? left.offset < right.offset : start(left.element) > start(right.element)
    }.map(\.element)
  }

  /// `getStatusText` of the jobs list.
  static func statusText(of job: Job) -> String {
    if job.conditions.isEmpty { return "Unknown" }
    if job.hasCondition("Complete") { return "Complete" }
    if job.hasCondition("Failed") { return "Failed" }
    if job.metadata.deletionTimestamp != nil {
      return job.finalizers.isEmpty ? "Terminating" : "Finalizing"
    }
    if job.hasCondition("Suspended") { return "Suspended" }
    if job.hasCondition("FailureTarget") { return "FailureTarget" }
    return "Running"
  }

  /// `getStatusClass`: the color of the status badge.
  static func statusTone(of job: Job) -> StatusTone? {
    switch statusText(of: job) {
    case "Complete": .success
    case "Failed", "FailureTarget": .error
    case "Running": .info
    case "Suspended": .warning
    default: nil
    }
  }

  /// `formatDuration(job.getJobDuration())`.
  static func durationText(of job: Job, now: Date = Date()) -> String {
    KubeDuration.format(milliseconds: job.duration(now: now) * 1000)
  }

  /// The "Pods Statuses" of the job details.
  static func podStatusesText(of job: Job) -> String {
    let status = job.status
    let counts = "\(status?.succeeded ?? 0) Succeeded / \(status?.failed ?? 0) Failed"
    if status?.ready == nil {
      return "\(status?.active ?? 0) Active / \(counts)"
    }
    return "\(status?.active ?? 0) Active (\(status?.ready ?? 0) Ready) / \(counts)"
  }

  // MARK: Cron jobs

  /// The schedule column: `never` for a schedule that cannot run.
  static func scheduleText(of cronJob: CronJob) -> String {
    cronJob.isNeverRun ? "never" : cronJob.schedule
  }

  /// The tooltip and the detail of a schedule: the schedule with its white space collapsed and the
  /// cron text spelled out, as `getScheduleFullDescription` does.
  static func scheduleDescription(of cronJob: CronJob) -> String {
    let schedule = cronJob.schedule.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
    let spelled = CronDescription.humanize(schedule)
    return "\(schedule) (\(spelled)\(cronJob.isNeverRun ? ", never ran" : ""))"
  }

  /// `getLastScheduleTime`: how long ago the cron job last ran, or `-`.
  static func lastScheduleText(of cronJob: CronJob, now: Date = Date()) -> String {
    guard let date = cronJob.lastScheduleDate else { return "-" }
    return KubeDuration.format(milliseconds: now.timeIntervalSince(date) * 1000)
  }

  /// The sort key of the Last schedule column: the time since the last run, 0 when there is none.
  static func lastScheduleSortKey(of cronJob: CronJob, now: Date = Date()) -> Double {
    cronJob.lastScheduleDate.map { now.timeIntervalSince($0) * 1000 } ?? 0
  }

  // MARK: Deployments

  /// `getReplicas` of the deployments list: `available/replicas`.
  static func replicasText(of deployment: Deployment) -> String {
    "\(deployment.status?.availableReplicas ?? 0)/\(deployment.status?.replicas ?? 0)"
  }

  /// The sort key of the Replicas column.
  static func replicasSortKey(of deployment: Deployment) -> Double {
    Double(deployment.status?.availableReplicas ?? 0) * 1_000_000 + Double(deployment.status?.replicas ?? 0)
  }

  /// The "Replicas" of the deployment details.
  static func replicasSummary(of deployment: Deployment) -> String {
    let status = deployment.status
    return "\(deployment.spec?.replicas ?? 0) desired, \(status?.updatedReplicas ?? 0) updated, "
      + "\(status?.replicas ?? 0) total, \(status?.availableReplicas ?? 0) available, "
      + "\(status?.unavailableReplicas ?? 0) unavailable"
  }

  // MARK: Conditions

  private static let conditionTypePriorities: [String: Int] = [
    "PodScheduled": 1, "PodReadyToStartContainers": 2, "ContainersReady": 3, "ArtifactInStorage": 3, "Released": 3,
    "Initialized": 4, "Ready": 5, "Synced": 6,
  ]

  /// `sortConditions`: the latest transition first, then the type by its priority.
  static func sortedConditions(_ conditions: [KubeCondition]) -> [KubeCondition] {
    func seconds(_ condition: KubeCondition) -> Int { ResourceDates.unixSeconds(condition.lastTransitionTime) }
    func priority(_ condition: KubeCondition) -> Int { conditionTypePriorities[condition.type] ?? 0 }
    return conditions.enumerated().sorted { left, right in
      let (a, b) = (left.element, right.element)
      if seconds(a) != seconds(b) { return seconds(a) > seconds(b) }
      if priority(a) != priority(b) { return priority(a) > priority(b) }
      return left.offset < right.offset
    }.map(\.element)
  }

  /// The cells of `KubeObjectConditionsList`: the conditions that are true, and `Ready`, with `Ready`
  /// first; one that is false or unknown reads `Not<Type>`.
  static func listedConditions(_ conditions: [KubeCondition]) -> [(name: String, condition: KubeCondition)] {
    let shown = sortedConditions(conditions).filter { $0.status == "True" || $0.type == "Ready" }
    let ready = shown.filter { $0.type == "Ready" }
    let others = shown.filter { $0.type != "Ready" }
    return (ready + others).map { condition in
      let negative = condition.status == "False" || condition.status == "Unknown"
      return (negative ? "Not\(condition.type)" : condition.type, condition)
    }
  }

  /// Whether a condition is shown as an error (`getClassName`).
  static func isFailing(_ condition: KubeCondition) -> Bool {
    condition.status == "False" || condition.status == "Unknown"
  }

  /// The lines of the tooltip of a condition, `Name: value` in the order of the names (`getTooltip`).
  @MainActor
  static func conditionLines(_ condition: KubeCondition, now: Date = Date()) -> [String] {
    let fields: [(String, String?)] = [
      ("lastHeartbeatTime", condition.lastHeartbeatTime), ("lastProbeTime", condition.lastProbeTime),
      ("lastTransitionTime", condition.lastTransitionTime), ("message", condition.message),
      ("reason", condition.reason), ("status", condition.status), ("type", condition.type),
    ]
    return fields.compactMap { key, value in
      guard let value else { return nil }
      let shown = ResourceTime.parse(value) != nil ? ResourceTimestampText.text(value, now: now) : value
      return "\(key.prefix(1).uppercased())\(key.dropFirst()): \(shown)"
    }
  }

  // MARK: Scale

  /// The most replicas the slider offers: 100, or twice the current number above 50.
  static func scaleMax(current: Int) -> Int {
    current <= 50 ? 100 : current * 2
  }

  /// Whether a scale up to `desired` from `current` needs the warning of the dialog.
  static func scaleWarning(current: Int, desired: Int) -> Bool {
    current < 10 && desired > 90
  }

  // MARK: Patches

  static let restartAnnotation = "kubectl.kubernetes.io/restartedAt"

  /// The patch of `restart`: a new `restartedAt` annotation on the pod template, which makes the
  /// controller roll the pods.
  static func restartPatch(now: Date = Date()) -> Data {
    let stamp = now.formatted(Date.ISO8601FormatStyle(includingFractionalSeconds: true))
    let body: [String: [String: [String: [String: [String: String]]]]] = [
      "spec": ["template": ["metadata": ["annotations": [restartAnnotation: stamp]]]]
    ]
    let encoder = JSONEncoder()
    encoder.outputFormatting = .withoutEscapingSlashes
    return (try? encoder.encode(body)) ?? Data()
  }

  /// The patch of `suspend` and `resume`.
  static func suspendPatch(_ suspend: Bool) -> Data {
    (try? JSONEncoder().encode(["spec": ["suspend": suspend]])) ?? Data()
  }
}
