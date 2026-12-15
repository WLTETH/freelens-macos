/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import DesignSystem
import Foundation
import KubeKit
import SidecarClient

/// What the menus of the workloads send to the cluster: restart, suspend and resume, scale and the
/// manual run of a cron job (`restart`, `suspend`, `resume`, `scale` and `create` of the workload
/// APIs).
enum WorkloadActions {
  /// Rolls the pods of a deployment, daemon set or stateful set by changing its pod template.
  static func restart<T: KubeModel>(_ object: T, client: KubeClient, now: Date = Date()) async throws {
    _ = try await client.patch(
      T.self, resource: T.resource, name: object.name, namespace: object.namespace,
      body: WorkloadLogic.restartPatch(now: now), strategy: .strategic)
  }

  /// Sets `spec.suspend` of a job or a cron job.
  static func setSuspended<T: KubeModel>(_ suspend: Bool, _ object: T, client: KubeClient) async throws {
    _ = try await client.patch(
      T.self, resource: T.resource, name: object.name, namespace: object.namespace,
      body: WorkloadLogic.suspendPatch(suspend), strategy: .strategic)
  }

  /// The replicas the workload has now, from its `/scale` sub-resource.
  static func currentReplicas<T: KubeModel>(of object: T, client: KubeClient) async throws -> Int {
    try await client.replicas(T.self, resource: T.resource, name: object.name, namespace: object.namespace)
  }

  static func scale<T: KubeModel>(_ object: T, to replicas: Int, client: KubeClient) async throws {
    try await client.scale(
      T.self, resource: T.resource, name: object.name, namespace: object.namespace, replicas: replicas)
  }

  /// Runs a cron job once: creates a job from its job template, owned by the cron job. The spec of the
  /// job is the `jobTemplate.spec` of the cron job as the cluster sends it, so fields the app has no
  /// model for (`dnsConfig`, `schedulingGates`, `hostUsers`, …) reach the job, as in Electron.
  static func trigger(_ cronJob: CronJob, jobName: String, client: KubeClient) async throws {
    guard cronJob.spec?.jobTemplate != nil else { throw WorkloadError.noJobTemplate(cronJob.name) }
    let raw = try await client.get(
      RawCronJobTemplate.self, resource: CronJob.resource, name: cronJob.name, namespace: cronJob.namespace)
    guard let spec = raw.spec?.jobTemplate?.spec else { throw WorkloadError.noJobTemplate(cronJob.name) }
    let body = TriggeredJob(
      spec: spec,
      metadata: .init(
        annotations: ["cronjob.kubernetes.io/instantiate": "manual"],
        ownerReferences: [
          .init(
            apiVersion: cronJob.apiVersion ?? ResourceLink.apiVersion(of: CronJob.resource), blockOwnerDeletion: true,
            controller: true, kind: cronJob.kind ?? CronJob.resource.kind, name: cronJob.name, uid: cronJob.uid)
        ]))
    _ = try await client.create(
      Job.self, resource: Job.resource, name: jobName, namespace: cronJob.namespace,
      body: try JSONEncoder().encode(body))
  }

  /// A cron job with its `jobTemplate.spec` kept as JSON, whatever it holds.
  struct RawCronJobTemplate: KubeObject {
    struct Spec: Codable, Sendable {
      struct Template: Codable, Sendable { var spec: JSONValue? }
      var jobTemplate: Template?
    }

    static let versionOptions = CronJob.versionOptions
    var metadata: KubeMetadata
    var spec: Spec?

    var uid: String? { metadata.uid }
    var name: String { metadata.name }
    var namespace: String? { metadata.namespace }
    var resourceVersion: String? { metadata.resourceVersion }
  }

  /// The body of the job a trigger creates.
  struct TriggeredJob: Encodable {
    struct Metadata: Encodable {
      var annotations: [String: String]
      var ownerReferences: [Owner]
    }

    struct Owner: Encodable {
      var apiVersion: String
      var blockOwnerDeletion: Bool
      var controller: Bool
      var kind: String
      var name: String
      var uid: String?
    }

    var spec: JSONValue
    var metadata: Metadata
  }
}

enum WorkloadError: LocalizedError, Equatable {
  case noJobTemplate(String)

  var errorDescription: String? {
    switch self {
    case .noJobTemplate(let name): "CronJob \(name) has no jobTemplate"
    }
  }
}

/// The items the kinds of this folder add to the menu of an object.
@MainActor
enum WorkloadMenus {
  /// A confirmation text with the name of the object in bold.
  static func message(_ before: String, _ name: String, _ after: String = "?") -> AttributedString {
    var bold = AttributedString(name)
    bold.inlinePresentationIntent = .stronglyEmphasized
    return AttributedString(before) + bold + AttributedString(after)
  }

  /// Logs, once the dock offers them (`createWorkloadLogsTab`).
  static func logs<T: KubeModel>(_ object: T, context: ResourceContext) -> ObjectMenuItem? {
    guard let open = context.actions.logs else { return nil }
    let reference = ResourceObjectRef(object, clusterId: context.clusterId)
    return ObjectMenuItem(id: "workload-logs", title: "Logs", systemImage: "text.alignleft") { open(reference, nil) }
  }

  /// Opens the scale dialog.
  static func scale<T: KubeModel>(_ object: T, kindName: String, context: ResourceContext) -> ObjectMenuItem {
    let client = context.session.client
    return ObjectMenuItem(id: "workload-scale", title: "Scale", systemImage: "arrow.up.left.and.arrow.down.right") {
      let model = WorkloadScaleModel(
        kindName: kindName, name: object.name,
        loadReplicas: { try await WorkloadActions.currentReplicas(of: object, client: client) },
        scale: { try await WorkloadActions.scale(object, to: $0, client: client) })
      WorkloadSheet.present { dismiss in WorkloadScaleDialog(model: model, dismiss: dismiss) }
    }
  }

  /// Asks, then rolls the pods of the object.
  static func restart<T: KubeModel>(_ object: T, kindName: String, context: ResourceContext) -> ObjectMenuItem {
    let client = context.session.client
    let name = object.name
    return ObjectMenuItem(
      id: "workload-restart", title: "Restart", systemImage: "arrow.triangle.2.circlepath",
      action: context.confirm.withConfirmation(
        ConfirmRequest(
          message: message("Are you sure you want to restart \(kindName) ", name), labelOk: "Restart",
          ok: { try await WorkloadActions.restart(object, client: client) })))
  }

  /// Suspend or resume, as the object is now (`isSuspend`).
  static func suspendOrResume<T: KubeModel>(
    _ object: T, isSuspended: Bool, kindName: String, context: ResourceContext
  ) -> ObjectMenuItem {
    let client = context.session.client
    let (title, image) = isSuspended ? ("Resume", "play.circle") : ("Suspend", "pause.circle")
    return ObjectMenuItem(
      id: isSuspended ? "workload-resume" : "workload-suspend", title: title, systemImage: image,
      action: context.confirm.withConfirmation(
        ConfirmRequest(
          message: message("\(title) \(kindName) ", object.name), labelOk: title,
          ok: { try await WorkloadActions.setSuspended(!isSuspended, object, client: client) })))
  }

  /// Opens the dialog that names the job and runs the cron job.
  static func trigger(_ cronJob: CronJob, context: ResourceContext) -> ObjectMenuItem {
    let client = context.session.client
    return ObjectMenuItem(id: "workload-trigger", title: "Trigger", systemImage: "play.circle.fill") {
      let model = WorkloadTriggerModel(
        cronJobName: cronJob.name, trigger: { try await WorkloadActions.trigger(cronJob, jobName: $0, client: client) })
      WorkloadSheet.present { dismiss in WorkloadTriggerDialog(model: model, dismiss: dismiss) }
    }
  }
}
