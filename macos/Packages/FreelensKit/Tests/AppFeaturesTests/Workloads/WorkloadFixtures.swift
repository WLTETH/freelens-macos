/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation
import KubeKit
import SidecarClient
import Synchronization

@testable import AppFeatures

/// A cluster API that answers each request by a script and records it.
final class ScriptedTransport: KubeTransport {
  private let recorded = Mutex<[KubeRequest]>([])
  private let script: @Sendable (KubeRequest) -> (status: Int, body: String)

  init(script: @escaping @Sendable (KubeRequest) -> (status: Int, body: String) = { _ in (200, #"{"metadata":{}}"#) }) {
    self.script = script
  }

  var requests: [KubeRequest] { recorded.withLock { $0 } }

  /// The requests that are not watches or lists, such as patches and posts.
  var writes: [KubeRequest] { requests.filter { $0.method != "GET" } }

  func send(_ request: KubeRequest) async throws -> KubeResponse {
    recorded.withLock { $0.append(request) }
    let answer = script(request)
    return KubeResponse(status: answer.status, body: Data(answer.body.utf8))
  }

  func stream(_ request: KubeRequest) async throws -> KubeStreamResponse {
    recorded.withLock { $0.append(request) }
    let (lines, _) = AsyncThrowingStream<Data, Error>.makeStream()
    return KubeStreamResponse(status: 200, lines: lines)
  }
}

/// Workload objects as the API sends them.
enum WorkloadFixtures {
  static func decode<T: Decodable>(_ type: T.Type, _ json: String) -> T {
    do {
      return try JSONDecoder().decode(type, from: Data(json.utf8))
    } catch {
      fatalError("Fixture does not decode: \(error)\n\(json)")
    }
  }

  static func metadata(
    _ name: String, namespace: String = "default", uid: String? = nil, created: String = "2026-01-01T10:00:00Z",
    extra: String = ""
  ) -> String {
    #"{"name":"\#(name)","namespace":"\#(namespace)","uid":"\#(uid ?? "uid-\(name)")","creationTimestamp":"\#(created)""#
      + #","selfLink":"/self/\#(name)"\#(extra)}"#
  }

  static let template =
    #"{"metadata":{"labels":{"app":"web"}},"spec":{"containers":[{"name":"c","image":"nginx"}],"nodeSelector":{"disk":"ssd"},"tolerations":[{"key":"k","operator":"Exists","effect":"NoSchedule"}],"affinity":{"nodeAffinity":{}}}}"#

  static func deployment(
    _ name: String = "web", namespace: String = "default", uid: String? = nil, replicas: Int = 3,
    status: String =
      #"{"replicas":3,"readyReplicas":2,"updatedReplicas":3,"availableReplicas":2,"unavailableReplicas":1,"conditions":[{"type":"Available","status":"True","lastTransitionTime":"2026-01-01T10:00:00Z"},{"type":"Progressing","status":"False","lastTransitionTime":"2026-01-01T11:00:00Z"}]}"#
  ) -> Deployment {
    decode(
      Deployment.self,
      #"{"apiVersion":"apps/v1","kind":"Deployment","metadata":\#(metadata(name, namespace: namespace, uid: uid)),"spec":{"replicas":\#(replicas),"selector":{"matchLabels":{"app":"web"}},"template":\#(template),"strategy":{"type":"RollingUpdate"}},"status":\#(status)}"#
    )
  }

  /// A deployment as the item of a list.
  static func deploymentJSON(_ name: String) -> String {
    #"{"metadata":\#(metadata(name)),"spec":{"replicas":1,"template":\#(template)}}"#
  }

  static func daemonSet(
    _ name: String = "agent", uid: String? = nil,
    status: String =
      #"{"desiredNumberScheduled":3,"currentNumberScheduled":3,"numberReady":2,"updatedNumberScheduled":3,"numberAvailable":2}"#
  ) -> DaemonSet {
    decode(
      DaemonSet.self,
      #"{"apiVersion":"apps/v1","kind":"DaemonSet","metadata":\#(metadata(name, uid: uid, extra: #","labels":{"tier":"infra"}"#)),"spec":{"selector":{"matchLabels":{"app":"web"}},"template":\#(template),"updateStrategy":{"type":"RollingUpdate"}},"status":\#(status)}"#
    )
  }

  static func statefulSet(_ name: String = "db", uid: String? = nil, replicas: Int = 2, ready: Int? = 1) -> StatefulSet
  {
    decode(
      StatefulSet.self,
      #"{"apiVersion":"apps/v1","kind":"StatefulSet","metadata":\#(metadata(name, uid: uid)),"spec":{"replicas":\#(replicas),"selector":{"matchLabels":{"app":"web"}},"template":\#(template)},"status":{\#(ready.map { #""readyReplicas":\#($0)"# } ?? "")}}"#
    )
  }

  static func replicaSet(
    _ name: String = "web-1", uid: String? = nil, owner: String? = nil, created: String = "2026-01-01T10:00:00Z"
  ) -> ReplicaSet {
    let owners =
      owner.map { #","ownerReferences":[{"apiVersion":"apps/v1","kind":"Deployment","name":"web","uid":"\#($0)"}]"# }
      ?? ""
    return decode(
      ReplicaSet.self,
      #"{"apiVersion":"apps/v1","kind":"ReplicaSet","metadata":\#(metadata(name, uid: uid, created: created, extra: owners)),"spec":{"replicas":3,"selector":{"matchLabels":{"app":"web"}},"template":\#(template)},"status":{"replicas":3,"availableReplicas":2,"readyReplicas":1}}"#
    )
  }

  static func job(
    _ name: String = "batch", uid: String? = nil, owner: String? = nil, conditions: String = "", suspend: Bool? = nil,
    status: String = #""startTime":"2026-01-01T10:00:00Z","completionTime":"2026-01-01T10:05:00Z","succeeded":1"#,
    deleting: Bool = false, finalizers: Bool = false
  ) -> Job {
    var extra =
      owner.map { #","ownerReferences":[{"apiVersion":"batch/v1","kind":"CronJob","name":"\#($0)","uid":"u"}]"# } ?? ""
    if deleting { extra += #","deletionTimestamp":"2026-01-02T00:00:00Z""# }
    if finalizers { extra += #","finalizers":["f"]"# }
    return decode(
      Job.self,
      #"{"apiVersion":"batch/v1","kind":"Job","metadata":\#(metadata(name, uid: uid, extra: extra)),"spec":{"completions":2,"parallelism":1,\#(suspend.map { #""suspend":\#($0),"# } ?? "")"template":\#(template)},"status":{\#(status)\#(conditions.isEmpty ? "" : #","conditions":[\#(conditions)]"#)}}"#
    )
  }

  static func cronJob(
    _ name: String = "nightly", schedule: String = "0 0 * * *", suspend: Bool? = nil, lastSchedule: String? = nil
  ) -> CronJob {
    decode(
      CronJob.self,
      #"{"apiVersion":"batch/v1","kind":"CronJob","metadata":\#(metadata(name)),"spec":{"schedule":"\#(schedule)","timeZone":"UTC",\#(suspend.map { #""suspend":\#($0),"# } ?? "")"jobTemplate":{"spec":{"completions":1,"template":\#(template)}}},"status":{\#(lastSchedule.map { #""lastScheduleTime":"\#($0)""# } ?? "")}}"#
    )
  }

  static func replicationController(_ name: String = "legacy", replicas: Int = 3, current: Int? = 2)
    -> ReplicationController
  {
    decode(
      ReplicationController.self,
      #"{"apiVersion":"v1","kind":"ReplicationController","metadata":\#(metadata(name)),"spec":{"replicas":\#(replicas),"selector":{"app":"web"},"minReadySeconds":5},"status":{\#(current.map { #""replicas":\#($0),"readyReplicas":1,"availableReplicas":1"# } ?? "")}}"#
    )
  }

  static func pod(
    _ name: String, namespace: String = "default", uid: String? = nil, owner: String? = nil,
    labels: [String: String] = ["app": "web"],
    phase: String = "Running", ready: Bool = true
  ) -> Pod {
    let owners =
      owner.map { #","ownerReferences":[{"apiVersion":"apps/v1","kind":"ReplicaSet","name":"x","uid":"\#($0)"}]"# }
      ?? ""
    let labelJSON = labels.map { #""\#($0.key)":"\#($0.value)""# }.joined(separator: ",")
    return decode(
      Pod.self,
      #"{"apiVersion":"v1","kind":"Pod","metadata":\#(metadata(name, namespace: namespace, uid: uid, extra: #","labels":{\#(labelJSON)}"# + owners)),"spec":{"containers":[{"name":"c","image":"nginx","ports":[{"containerPort":80,"name":"http"}]}],"nodeName":"n1"},"status":{"phase":"\#(phase)","conditions":[{"type":"Ready","status":"\#(ready ? "True" : "False")"}]}}"#
    )
  }
}

/// Waits until the condition holds. The limit is long, because a loaded machine runs the watch tasks late;
/// a test that waits for nothing never reaches it.
@MainActor
func waitUntilLoaded(_ condition: @MainActor () -> Bool) async {
  let deadline = ContinuousClock.now + .seconds(60)
  while !condition(), ContinuousClock.now < deadline {
    try? await Task.sleep(for: .milliseconds(10))
  }
}
