/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation
import KubeKit
import SidecarClient

/// The annotation a node carries while Freelens drains it. Its value is the installation id of the
/// Freelens that runs the drain.
enum NodeDrainMark {
  static let annotation = "freelens.app/drain"

  /// The installation that drains the node, if one does (`drainingInstallation`).
  static func owner(of node: Node) -> String? {
    node.metadata.annotations?[annotation].flatMap { $0.isEmpty ? nil : $0 }
  }

  /// Cordons the node and marks it as drained by `installationId`: a merge patch, so that everything else
  /// in the node stays.
  static func markPatch(installationId: String) throws -> Data {
    try JSONSerialization.data(
      withJSONObject: ["metadata": ["annotations": [annotation: installationId]], "spec": ["unschedulable": true]],
      options: [.sortedKeys])
  }

  /// Removes the mark, and only if it is still the one of `installationId`: the test fails the patch when
  /// another installation has set its own in the meantime. A JSON pointer escapes `/` as `~1`.
  static func unmarkPatch(installationId: String) throws -> Data {
    let path = "/metadata/annotations/\(annotation.replacingOccurrences(of: "/", with: "~1"))"
    let operations: [[String: Any]] = [
      ["op": "test", "path": path, "value": installationId], ["op": "remove", "path": path],
    ]
    return try JSONSerialization.data(withJSONObject: operations, options: [.sortedKeys])
  }

  private static let namePattern = try! NSRegularExpression(pattern: #"^[a-z0-9]([-a-z0-9.]*[a-z0-9])?$"#)

  /// `nodeDrainTargetError`: a node name is a DNS subdomain of at most 253 characters.
  static func isValidNodeName(_ name: String) -> Bool {
    !name.isEmpty && name.count <= 253
      && namePattern.firstMatch(in: name, range: NSRange(name.startIndex..., in: name)) != nil
  }
}

/// A line the drain writes, as `kubectl drain` writes it to its output or its error output.
struct NodeDrainLine: Sendable, Equatable {
  var text: String
  var isError = false
}

/// The parts of a pod that decide whether `kubectl drain` removes it. A pod model of the app leaves out
/// `controller` of its owners and the kind of its volumes, which the filters read.
struct DrainPod: KubeObject, Equatable {
  struct Metadata: Codable, Equatable {
    var name: String
    var namespace: String?
    var uid: String?
    var resourceVersion: String?
    var selfLink: String?
    var deletionTimestamp: String?
    var annotations: [String: String]?
    var ownerReferences: [Owner]?
  }

  struct Owner: Codable, Equatable {
    var kind: String
    var name: String
    var controller: Bool?
  }

  struct Spec: Codable, Equatable {
    struct Volume: Codable, Equatable {
      var emptyDir: JSONValue?
    }

    var volumes: [Volume]?
  }

  struct Status: Codable, Equatable {
    var phase: String?
  }

  var metadata: Metadata
  var spec: Spec?
  var status: Status?

  var uid: String? { metadata.uid }
  var name: String { metadata.name }
  var namespace: String? { metadata.namespace.flatMap { $0.isEmpty ? nil : $0 } }
  var resourceVersion: String? { metadata.resourceVersion }

  /// `metav1.GetControllerOf`: the owner that controls the pod.
  var controller: Owner? { metadata.ownerReferences?.first { $0.controller == true } }

  func completing(kind: String?, apiVersion: String?, selfLink: String) -> DrainPod {
    var copy = self
    if copy.metadata.selfLink?.isEmpty ?? true { copy.metadata.selfLink = selfLink }
    return copy
  }
}

/// A drain that cannot go on.
struct NodeDrainError: Error, Equatable, CustomStringConvertible {
  var description: String
}

/// Drains a node as `kubectl drain NODE --delete-emptydir-data --ignore-daemonsets --force` does, the
/// command the Electron app runs in a terminal tab: it cordons the node, lists its pods, asks for the
/// eviction of each, and waits until they are gone. Freelens marks the node first, and removes the mark
/// when the drain ends, whichever way it ends.
struct NodeDrainer: Sendable {
  let client: KubeClient
  let installationId: String
  /// The time between two looks at an evicted pod, `interval: 1 * time.Second`.
  var pollInterval: Duration = .seconds(1)
  /// The wait after the cluster refuses an eviction for now (429).
  var retryInterval: Duration = .seconds(5)
  /// `--timeout` of kubectl: none by default, as `kubectl drain` runs without it.
  var timeout: Duration?
  var sleep: @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }

  // MARK: Run

  /// Runs the drain. A cancelled task stops it, as Ctrl+C stops kubectl; the node stays cordoned.
  func drain(node name: String, emit: @escaping @MainActor @Sendable (NodeDrainLine) -> Void) async throws {
    guard NodeDrainMark.isValidNodeName(name) else { throw NodeDrainError(description: "Invalid node name.") }
    await emit(NodeDrainLine(text: "Preparing the drain of \(name) ..."))

    let current = try await client.get(Node.self, resource: Node.resource, name: name)
    if let owner = NodeDrainMark.owner(of: current), owner != installationId {
      throw NodeDrainError(description: "\(name) is already being drained by another installation of Freelens.")
    }

    do {
      _ = try await client.patch(
        Node.self, resource: Node.resource, name: name, body: NodeDrainMark.markPatch(installationId: installationId),
        strategy: .merge)
    } catch {
      throw NodeDrainError(description: "Cannot mark \(name) as draining: \(Self.message(error))")
    }

    do {
      try await run(node: name, emit: emit)
    } catch {
      await unmark(node: name)
      throw error
    }
    await unmark(node: name)
  }

  /// Removes the mark of this installation, never the mark of another one. The node stays cordoned.
  func unmark(node name: String) async {
    guard let body = try? NodeDrainMark.unmarkPatch(installationId: installationId) else { return }
    // A drain that was cancelled still removes its mark.
    await Task.detached {
      _ = try? await client.patch(Node.self, resource: Node.resource, name: name, body: body, strategy: .json)
    }.value
  }

  private func run(node name: String, emit: @escaping @MainActor @Sendable (NodeDrainLine) -> Void) async throws {
    // `RunCordonOrUncordon`: the mark has cordoned the node already.
    let node = try await client.get(Node.self, resource: Node.resource, name: name)
    if node.isUnschedulable {
      await emit(NodeDrainLine(text: "node/\(name) already cordoned"))
    } else {
      _ = try await client.patch(
        Node.self, resource: Node.resource, name: name, body: Data(#"{"spec":{"unschedulable":true}}"#.utf8),
        strategy: .strategic)
      await emit(NodeDrainLine(text: "node/\(name) cordoned"))
    }

    let plan = try await podsToDelete(node: name)
    if !plan.warnings.isEmpty { await emit(NodeDrainLine(text: "WARNING: \(plan.warnings)", isError: true)) }
    if !plan.errors.isEmpty {
      throw NodeDrainError(description: "error: unable to drain node \"\(name)\", aborting command...\n" + plan.errors.joined(separator: "\n"))
    }

    try await deleteOrEvict(plan.pods, emit: emit)
    await emit(NodeDrainLine(text: "node/\(name) drained"))
  }

  // MARK: Which pods

  /// The pods to remove and what the filters said about the others.
  struct Plan: Equatable {
    var pods: [DrainPod]
    var warnings: String
    var errors: [String]
  }

  static let daemonSetWarning = "ignoring DaemonSet-managed Pods"
  static let localStorageWarning = "deleting Pods with local storage"
  static let unmanagedWarning = "deleting Pods that declare no controller"

  /// `GetPodsForDeletion`: the pods of the node, each run through the filters in order until one keeps it
  /// out. Of a pod that runs through all, the last filter's word counts.
  func podsToDelete(node name: String) async throws -> Plan {
    let list = try await client.list(
      DrainPod.self, resource: Pod.resource, query: KubeQuery(fieldSelector: ["spec.nodeName=\(name)"]))
    var pods: [DrainPod] = []
    var warnings: [String: [String]] = [:]
    var errors: [String] = []

    for pod in list.items {
      let status = try await Self.status(of: pod, client: client)
      let label = "\(pod.namespace ?? "")/\(pod.name)"
      switch status {
      case .delete(let warning):
        pods.append(pod)
        if let warning { warnings[warning, default: []].append(label) }
      case .skip(let warning):
        if let warning { warnings[warning, default: []].append(label) }
      case .error(let message):
        errors.append("error: cannot delete \(message): \(label)")
      }
    }
    let text = warnings.keys.sorted().map { "\($0): \(warnings[$0]!.joined(separator: ", "))" }.joined(separator: "; ")
    return Plan(pods: pods, warnings: text, errors: errors)
  }

  enum PodStatus: Equatable {
    case delete(warning: String?)
    case skip(warning: String?)
    case error(String)
  }

  /// The filters of `kubectl drain` with `--ignore-daemonsets`, `--delete-emptydir-data` and `--force`.
  static func status(of pod: DrainPod, client: KubeClient) async throws -> PodStatus {
    var status = PodStatus.delete(warning: nil)

    // daemonSetFilter
    if let controller = pod.controller, controller.kind == "DaemonSet" {
      do {
        _ = try await client.get(
          DaemonSet.self, resource: DaemonSet.resource, name: controller.name, namespace: pod.namespace)
      } catch let error as KubeError {
        // An orphaned pod is removed with a warning, as `--force` does.
        // The later filters decide the warning, as in kubectl, so none is kept here.
        if error.code == 404 { return .delete(warning: nil) }
        return .error(message(error))
      }
      return .skip(warning: daemonSetWarning)
    }

    // mirrorPodFilter
    if pod.metadata.annotations?["kubernetes.io/config.mirror"] != nil { return .skip(warning: nil) }

    // localStorageFilter
    if (pod.spec?.volumes ?? []).contains(where: { $0.emptyDir != nil }) {
      status = .delete(warning: localStorageWarning)
    }

    // unreplicatedFilter
    if pod.status?.phase == "Succeeded" || pod.status?.phase == "Failed" {
      status = .delete(warning: nil)
    } else if pod.controller != nil {
      status = .delete(warning: nil)
    } else {
      status = .delete(warning: unmanagedWarning)
    }
    return status
  }

  // MARK: Eviction

  /// What the cluster offers to remove a pod: the eviction of a version of the policy group, or none.
  struct Eviction: Equatable {
    var apiVersion: String
  }

  /// `CheckEvictionSupport`: the `pods/eviction` resource of the core group lists the group and version
  /// of the eviction the cluster takes.
  func evictionSupport() async throws -> Eviction? {
    let data = try await client.send(KubeRequest(path: KubeClient.apiBase + "/api/v1"))
    guard let list = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
      let resources = list["resources"] as? [[String: Any]]
    else { return nil }
    for resource in resources where resource["name"] as? String == "pods/eviction" && resource["kind"] as? String == "Eviction" {
      if let group = resource["group"] as? String, let version = resource["version"] as? String,
        !group.isEmpty, !version.isEmpty
      {
        return Eviction(apiVersion: "\(group)/\(version)")
      }
    }
    return nil
  }

  func deleteOrEvict(_ pods: [DrainPod], emit: @escaping @MainActor @Sendable (NodeDrainLine) -> Void) async throws {
    guard !pods.isEmpty else { return }
    let eviction = try await evictionSupport()
    var failures: [String] = []

    try await withThrowingTaskGroup(of: String?.self) { group in
      for pod in pods {
        group.addTask { try await removeAndWait(pod, eviction: eviction, emit: emit) }
      }
      for try await failure in group { if let failure { failures.append(failure) } }
    }
    if !failures.isEmpty {
      throw NodeDrainError(description: "error: unable to drain node, due to error: " + failures.joined(separator: ", "))
    }
  }

  /// Evicts one pod and waits until it is gone. Returns the failure, if any.
  private func removeAndWait(
    _ pod: DrainPod, eviction: Eviction?, emit: @escaping @MainActor @Sendable (NodeDrainLine) -> Void
  ) async throws -> String? {
    let namespace = pod.namespace ?? ""
    let label = "pods/\"\(pod.name)\" -n \"\(namespace)\""
    let deadline = timeout.map { ContinuousClock.now + $0 }
    var refreshPod = false
    await emit(NodeDrainLine(text: "evicting pod \(namespace)/\(pod.name)"))
    while true {
      try Task.checkCancellation()
      if let deadline, ContinuousClock.now >= deadline {
        return "error when evicting \(label): global timeout reached: \(timeout!)"
      }
      // After a wait the pod is read again; a failed read leaves the pod as it was.
      var active = pod
      if refreshPod {
        if let fresh = try? await client.get(
          DrainPod.self, resource: Pod.resource, name: pod.name, namespace: pod.namespace)
        {
          active = fresh
        }
        refreshPod = false
      }
      do {
        if let eviction {
          try await evict(active, eviction: eviction)
        } else {
          _ = try await client.delete(DrainPod.self, resource: Pod.resource, name: pod.name, namespace: pod.namespace)
        }
        break
      } catch let error as KubeError {
        if error.code == 404 { return nil }
        if error.code == 429 {
          await emit(
            NodeDrainLine(
              text: "error when evicting \(label) (will retry after 5s): \(Self.message(error))", isError: true))
          try await sleep(retryInterval)
          continue
        }
        // Creating evictions in a terminating namespace is forbidden. A pod that is deleting already is waited
        // for below; any other pod is read again and tried again, as the namespace removes it soon.
        if error.code == 403, Self.message(error).contains("because it is being terminated") {
          if active.metadata.deletionTimestamp != nil { break }
          await emit(
            NodeDrainLine(
              text: "error when evicting \(label) (will retry after 5s): \(Self.message(error))", isError: true))
          try await sleep(retryInterval)
          refreshPod = true
          continue
        }
        return "error when evicting \(label): \(Self.message(error))"
      }
    }

    do {
      try await waitForDelete(pod, deadline: deadline)
      await emit(NodeDrainLine(text: "pod/\(pod.name) evicted"))
      return nil
    } catch is CancellationError {
      throw CancellationError()
    } catch {
      return "error when waiting for pod \"\(pod.name)\" in namespace \"\(namespace)\" to terminate: \(Self.message(error))"
    }
  }

  /// The eviction request of a pod: `Evictions(ns).Evict`, a POST of the object to the sub-resource.
  func evict(_ pod: DrainPod, eviction: Eviction) async throws {
    _ = try await client.send(try Self.evictionRequest(for: pod, eviction: eviction))
  }

  static func evictionRequest(for pod: DrainPod, eviction: Eviction) throws -> KubeRequest {
    let namespace = pod.namespace ?? ""
    let body: [String: Any] = [
      "kind": "Eviction", "apiVersion": eviction.apiVersion,
      "metadata": ["name": pod.name, "namespace": namespace, "creationTimestamp": NSNull()],
    ]
    return KubeRequest(
      method: "POST",
      path: KubeClient.apiBase + "/api/v1/namespaces/\(segment(namespace))/pods/\(segment(pod.name))/eviction",
      headers: ["Content-Type": "application/json"], body: try JSONSerialization.data(withJSONObject: body, options: [.sortedKeys]))
  }

  /// `waitForDelete`: looks at the pod every second until it is gone, or replaced by a pod with another uid.
  private func waitForDelete(_ pod: DrainPod, deadline: ContinuousClock.Instant?) async throws {
    while true {
      if let deadline, ContinuousClock.now >= deadline {
        throw NodeDrainError(description: "global timeout reached: \(timeout!)")
      }
      do {
        let current = try await client.get(DrainPod.self, resource: Pod.resource, name: pod.name, namespace: pod.namespace)
        if current.uid != pod.uid { return }
      } catch let error as KubeError where error.code == 404 {
        return
      }
      try await sleep(pollInterval)
    }
  }

  // MARK: Text

  private static func segment(_ value: String) -> String {
    var allowed = CharacterSet.alphanumerics
    allowed.insert(charactersIn: "-._~")
    return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
  }

  /// The message of a failure, as the API server worded it.
  static func message(_ error: Error) -> String {
    switch error {
    case KubeError.status(let status): status.message.isEmpty ? status.explanation : status.message
    case KubeError.http(let code): "HTTP \(code)"
    case KubeError.invalidResponse(let text): text
    default: String(describing: error)
    }
  }
}
