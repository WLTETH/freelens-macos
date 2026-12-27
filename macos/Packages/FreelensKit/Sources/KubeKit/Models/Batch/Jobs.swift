/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation
import SidecarClient

public struct JobTemplate: Codable, Sendable, Equatable {
  public var metadata: KubeMetadata?
  public var spec: JobSpec?
}

public struct JobSpec: Codable, Sendable, Equatable {
  public var parallelism: Int?
  public var completions: Int?
  public var activeDeadlineSeconds: Int?
  public var backoffLimit: Int?
  public var backoffLimitPerIndex: Int?
  public var maxFailedIndexes: Int?
  public var selector: LabelSelector?
  public var manualSelector: Bool?
  public var template: PodTemplateSpec?
  public var ttlSecondsAfterFinished: Int?
  public var completionMode: String?
  public var suspend: Bool?
  public var podReplacementPolicy: String?
  public var managedBy: String?
  public var podFailurePolicy: JSONValue?
  public var successPolicy: JSONValue?
}

public struct JobStatus: Codable, Sendable, Equatable {
  public var startTime: String?
  public var completionTime: String?
  public var active: Int?
  public var succeeded: Int?
  public var failed: Int?
  public var terminating: Int?
  public var completedIndexes: String?
  public var failedIndexes: String?
  public var ready: Int?
  public var conditions: [KubeCondition]?
}

/// `Job` of `packages/kube-object`.
public struct Job: KubeModel {
  public static let resource = KubeResource(
    group: "batch", version: "v1", plural: "jobs", kind: "Job", isNamespaced: true)
  public static let versionOptions = KubeVersionOptions(checkPreferredVersion: true)

  public var kind: String?
  public var apiVersion: String?
  public var metadata: KubeMetadata
  public var spec: JobSpec?
  public var status: JobStatus?

  /// `getSuspendFlag()`: `true` or `false`.
  public var suspendFlag: String { String(spec?.suspend ?? false) }
  public var selectors: [String] { KubeLabels.stringify(spec?.selector?.matchLabels) }
  public var nodeSelectors: [String] { spec?.template?.nodeSelectors ?? [] }
  public var templateLabels: [String] { spec?.template?.labelStrings ?? [] }
  public var tolerations: [Toleration] { spec?.template?.tolerations ?? [] }
  public var affinityNumber: Int { spec?.template?.affinityNumber ?? 0 }
  public var desiredCompletions: Int { spec?.completions ?? 0 }
  /// `getCompletions()`: the succeeded pods.
  public var completions: Int { status?.succeeded ?? 0 }
  public var parallelism: Int? { spec?.parallelism }
  public var conditions: [KubeCondition] { status?.conditions ?? [] }
  /// `getCondition()`: the first condition that is true.
  public var condition: KubeCondition? { conditions.first { $0.status == "True" } }
  public var images: [String] { spec?.template?.images() ?? [] }
  public var isSuspended: Bool? { spec?.suspend }

  /// `hasCondition()`.
  public func hasCondition(_ type: String) -> Bool { conditions.contains { $0.type == type } }

  /// `getJobDuration()` in seconds: until the completion time, or until `now` while it runs.
  public func duration(now: Date = Date()) -> TimeInterval {
    guard let start = status?.startTime.flatMap(KubeTime.parse) else { return 0 }
    guard let end = status?.completionTime.flatMap(KubeTime.parse) else { return now.timeIntervalSince(start) }
    return end.timeIntervalSince(start)
  }
}

public struct CronJobSpec: Codable, Sendable, Equatable {
  public var schedule: String?
  public var timeZone: String?
  public var startingDeadlineSeconds: Int?
  public var concurrencyPolicy: String?
  public var suspend: Bool?
  public var jobTemplate: JobTemplate?
  public var successfulJobsHistoryLimit: Int?
  public var failedJobsHistoryLimit: Int?
}

public struct CronJobStatus: Codable, Sendable, Equatable {
  public var active: [ObjectReference]?
  public var lastScheduleTime: String?
  public var lastSuccessfulTime: String?
}

/// `CronJob` of `packages/kube-object`.
public struct CronJob: KubeModel {
  public static let resource = KubeResource(
    group: "batch", version: "v1", plural: "cronjobs", kind: "CronJob", isNamespaced: true)
  public static let versionOptions = KubeVersionOptions(checkPreferredVersion: true)

  public var kind: String?
  public var apiVersion: String?
  public var metadata: KubeMetadata
  public var spec: CronJobSpec?
  public var status: CronJobStatus?

  private var jobTemplate: PodTemplateSpec? { spec?.jobTemplate?.spec?.template }

  public var suspendFlag: String { String(spec?.suspend ?? false) }
  public var jobSuspendFlag: String { String(spec?.jobTemplate?.spec?.suspend ?? false) }
  public var schedule: String { spec?.schedule ?? "" }
  public var isSuspended: Bool? { spec?.suspend }
  public var isJobSuspended: Bool? { spec?.jobTemplate?.spec?.suspend }
  public var lastScheduleDate: Date? { status?.lastScheduleTime.flatMap(KubeTime.parse) }
  public var lastSuccessfulDate: Date? { status?.lastSuccessfulTime.flatMap(KubeTime.parse) }

  public var jobSelectors: [String] { KubeLabels.stringify(spec?.jobTemplate?.spec?.selector?.matchLabels) }
  public var jobNodeSelectors: [String] { jobTemplate?.nodeSelectors ?? [] }
  public var jobTemplateLabels: [String] { jobTemplate?.labelStrings ?? [] }
  public var jobTolerations: [Toleration] { jobTemplate?.tolerations ?? [] }
  public var jobAffinityNumber: Int { jobTemplate?.affinityNumber ?? 0 }
  public var jobDesiredCompletions: Int { spec?.jobTemplate?.spec?.completions ?? 0 }
  public var jobParallelism: Int? { spec?.jobTemplate?.spec?.parallelism }

  /// `isNeverRun()`: the schedule names a day that its month does not have, such as `0 0 31 2 *`.
  /// A schedule that starts with `@`, or whose day or month is not a number, can run.
  public var isNeverRun: Bool {
    let schedule = schedule
    let daysInMonth = [31, 29, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31]
    if schedule.hasPrefix("@") { return false }

    let stamps = schedule.split(separator: " ", omittingEmptySubsequences: false)
    guard stamps.count >= 3, let day = Double(stamps[stamps.count - 3]),
      let month = Int(stamps[stamps.count - 2]), (1...12).contains(month)
    else { return false }
    return day > Double(daysInMonth[month - 1])
  }
}
