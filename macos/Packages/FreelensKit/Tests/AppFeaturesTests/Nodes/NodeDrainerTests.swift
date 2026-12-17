/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation
import KubeKit
import SidecarClient
import Synchronization
import Testing

@testable import AppFeatures

/// The text of the lines a drain wrote.
private final class DrainLog: Sendable {
  private let storage = Mutex<[NodeDrainLine]>([])
  var lines: [NodeDrainLine] { storage.withLock { $0 } }
  var texts: [String] { lines.map(\.text) }
  @MainActor func append(_ line: NodeDrainLine) { storage.withLock { $0.append(line) } }
}

/// What a drain of node `n1` finds in the cluster.
private final class DrainCluster: Sendable {
  struct State {
    var cordoned = false
    var annotation: String?
    var evictionAnswers: [String: [Int]] = [:]
    var pods: [String: String] = [:]
    var gone: Set<String> = []
    var evictionSupported = true
    var terminatingNamespace = false
    var stuckNamespace = false
    var deleting = false
  }

  final class Box: Sendable {
    let state: Mutex<State>
    init(_ initial: State) { state = Mutex(initial) }
  }

  let box: Box
  func finish(_ name: String) { box.state.withLock { _ = $0.gone.insert(name) } }
  var annotation: String? { box.state.withLock { $0.annotation } }
  let transport: ScriptedTransport

  static func pod(
    _ name: String, namespace: String = "default", owner: (kind: String, name: String)? = ("ReplicaSet", "rs"),
    annotations: String = "", volumes: String = "", phase: String = "Running"
  ) -> String {
    let refs = owner.map { #","ownerReferences":[{"kind":"\#($0.kind)","name":"\#($0.name)","controller":true}]"# } ?? ""
    let notes = annotations.isEmpty ? "" : #","annotations":{\#(annotations)}"#
    return
      #"{"metadata":{"name":"\#(name)","namespace":"\#(namespace)","uid":"uid-\#(name)"\#(refs)\#(notes)},"spec":{"nodeName":"n1","volumes":[\#(volumes)]},"status":{"phase":"\#(phase)"}}"#
  }

  init(pods: [String], annotation: String? = nil, evictionAnswers: [String: [Int]] = [:], evictionSupported: Bool = true,
    terminatingNamespace: Bool = false, stuckNamespace: Bool = false
  ) {
    var initial = State()
    initial.annotation = annotation
    initial.evictionAnswers = evictionAnswers
    initial.evictionSupported = evictionSupported
    initial.terminatingNamespace = terminatingNamespace
    initial.stuckNamespace = stuckNamespace
    let box = Box(initial)
    self.box = box
    let list = pods.joined(separator: ",")
    transport = ScriptedTransport { request in
      let path = String(request.path.dropFirst(KubeClient.apiBase.count).prefix { $0 != "?" })
      return box.state.withLock { state in
        switch (request.method, path) {
        case ("GET", "/api/v1/nodes/n1"):
          let note = state.annotation.map { #","annotations":{"freelens.app/drain":"\#($0)"}"# } ?? ""
          return (
            200,
            #"{"metadata":{"name":"n1"\#(note)},"spec":{\#(state.cordoned ? #""unschedulable":true"# : "")}}"#
          )
        case ("PATCH", "/api/v1/nodes/n1"):
          state.cordoned = true
          if let body = request.body, String(decoding: body, as: UTF8.self).contains("freelens.app/drain") {
            if String(decoding: body, as: UTF8.self).contains(#""op""#) { state.annotation = nil }
          }
          return (200, #"{"metadata":{"name":"n1"}}"#)
        case ("GET", "/api/v1/pods"):
          return (200, #"{"kind":"List","metadata":{"resourceVersion":"1"},"items":[\#(list)]}"#)
        case ("GET", "/api/v1"):
          return state.evictionSupported
            ? (200, #"{"resources":[{"name":"pods/eviction","kind":"Eviction","group":"policy","version":"v1"}]}"#)
            : (200, #"{"resources":[{"name":"pods","kind":"Pod"}]}"#)
        case ("GET", _) where path.hasPrefix("/apis/apps/v1/namespaces/default/daemonsets/"):
          if path.hasSuffix("/forbidden") {
            return (403, #"{"kind":"Status","code":403,"message":"daemonsets.apps is forbidden"}"#)
          }
          return path.hasSuffix("/missing")
            ? (404, #"{"kind":"Status","code":404,"message":"daemonsets.apps \"missing\" not found"}"#)
            : (200, #"{"metadata":{"name":"ds"}}"#)
        case ("POST", _) where path.hasSuffix("/eviction"):
          let name = path.split(separator: "/")[5]
          if state.stuckNamespace {
            return (403, #"{"kind":"Status","code":403,"message":"unable to create new content because it is being terminated"}"#)
          }
          if state.terminatingNamespace {
            state.terminatingNamespace = false
            state.gone.insert(String(name))
            return (403, #"{"kind":"Status","code":403,"message":"unable to create new content because it is being terminated"}"#)
          }
          var answers = state.evictionAnswers[String(name)] ?? [201]
          let answer = answers.count > 1 ? answers.removeFirst() : answers[0]
          state.evictionAnswers[String(name)] = answers
          if answer == 429 {
            return (429, #"{"kind":"Status","code":429,"message":"Cannot evict pod as it would violate the budget."}"#)
          }
          if answer == 404 { return (404, #"{"kind":"Status","code":404,"message":"not found"}"#) }
          state.gone.insert(String(name))
          return (answer, #"{"kind":"Status","code":\#(answer)}"#)
        case ("DELETE", _):
          state.gone.insert(String(path.split(separator: "/").last ?? ""))
          return (200, #"{"metadata":{}}"#)
        case ("GET", _) where path.hasPrefix("/api/v1/namespaces/default/pods/"):
          let name = String(path.split(separator: "/").last ?? "")
          if state.stuckNamespace && !state.gone.contains(name) { state.deleting = true }
          let stamp = state.deleting ? #","deletionTimestamp":"2026-01-01T10:00:00Z""# : ""
          return state.gone.contains(name)
            ? (404, #"{"kind":"Status","code":404,"message":"not found"}"#)
            : (200, #"{"metadata":{"name":"\#(name)","uid":"uid-\#(name)"\#(stamp)}}"#)
        default:
          return (404, #"{"kind":"Status","code":404,"message":"unexpected \#(request.method) \#(path)"}"#)
        }
      }
    }
  }

  var drainer: NodeDrainer {
    var drainer = NodeDrainer(client: KubeClient(transport: transport), installationId: "me")
    drainer.sleep = { _ in await Task.yield() }
    return drainer
  }

  var summary: [String] {
    transport.requests.filter { $0.method != "GET" || $0.path.contains("/pods/") }.map {
      "\($0.method) " + String($0.path.dropFirst(KubeClient.apiBase.count).prefix { $0 != "?" })
    }
  }
}

@Suite struct NodeDrainerTests {
  @Test func marksAndUnmarksWithTheBodiesOfTheMarkAndTheTest() throws {
    let mark = try JSONValue.parse(NodeDrainMark.markPatch(installationId: "me"))
    #expect(mark == ["metadata": ["annotations": ["freelens.app/drain": "me"]], "spec": ["unschedulable": true]])
    let unmark = try JSONValue.parse(NodeDrainMark.unmarkPatch(installationId: "me"))
    #expect(
      unmark == [
        ["op": "test", "path": "/metadata/annotations/freelens.app~1drain", "value": "me"],
        ["op": "remove", "path": "/metadata/annotations/freelens.app~1drain"],
      ])
  }

  @Test func knowsWhoDrainsANode() {
    #expect(NodeDrainMark.owner(of: NodeFixtures.node()) == nil)
    #expect(NodeDrainMark.owner(of: NodeFixtures.node(annotations: #""freelens.app/drain":"x""#)) == "x")
    #expect(NodeDrainMark.owner(of: NodeFixtures.node(annotations: #""freelens.app/drain":"""#)) == nil)
  }

  @Test(arguments: [("n1", true), ("node-1.example.com", true), ("", false), ("N1", false), ("-a", false), ("a b", false), ("a;b", false)])
  func checksTheNodeName(name: String, valid: Bool) {
    #expect(NodeDrainMark.isValidNodeName(name) == valid)
  }

  @Test func buildsTheEvictionLikeKubectl() throws {
    let pod = WorkloadFixtures.decode(DrainPod.self, DrainCluster.pod("web 1", namespace: "ns"))
    let request = try NodeDrainer.evictionRequest(for: pod, eviction: .init(apiVersion: "policy/v1"))
    #expect(request.method == "POST")
    #expect(request.path == KubeClient.apiBase + "/api/v1/namespaces/ns/pods/web%201/eviction")
    let body = try JSONValue.parse(try #require(request.body))
    #expect(
      body == [
        "kind": "Eviction", "apiVersion": "policy/v1",
        "metadata": ["name": "web 1", "namespace": "ns", "creationTimestamp": JSONValue.null],
      ])
  }

  @Test func evictsEveryPodAndRemovesTheMark() async throws {
    let cluster = DrainCluster(pods: [DrainCluster.pod("a"), DrainCluster.pod("b")])
    let log = DrainLog()
    try await cluster.drainer.drain(node: "n1") { log.append($0) }

    let writes = cluster.transport.writes.map {
      "\($0.method) " + String($0.path.dropFirst(KubeClient.apiBase.count).prefix { $0 != "?" })
    }
    #expect(writes.first == "PATCH /api/v1/nodes/n1")
    #expect(writes.contains("POST /api/v1/namespaces/default/pods/a/eviction"))
    #expect(writes.contains("POST /api/v1/namespaces/default/pods/b/eviction"))
    #expect(writes.last == "PATCH /api/v1/nodes/n1")
    #expect(log.texts.contains("node/n1 cordoned") || log.texts.contains("node/n1 already cordoned"))
    #expect(log.texts.contains("pod/a evicted") && log.texts.contains("pod/b evicted"))
    #expect(log.texts.last == "node/n1 drained")
    // The first patch marks, the last one removes the mark with a JSON patch.
    let last = try #require(cluster.transport.writes.last)
    #expect(last.headers["Content-Type"] == "application/json-patch+json")
    #expect(cluster.annotation == nil)
  }

  @Test func listsThePodsOfTheNodeByField() async throws {
    let cluster = DrainCluster(pods: [])
    try await cluster.drainer.drain(node: "n1") { _ in }
    let list = try #require(cluster.transport.requests.first { $0.path.contains("/api/v1/pods?") })
    #expect(list.path.contains("fieldSelector=spec.nodeName%3Dn1") || list.path.contains("fieldSelector=spec.nodeName=n1"))
  }

  @Test func retriesAnEvictionThatABudgetRefusedAfterFiveSeconds() async throws {
    let cluster = DrainCluster(pods: [DrainCluster.pod("a")], evictionAnswers: ["a": [429, 429, 201]])
    let slept = Mutex<[Duration]>([])
    var drainer = cluster.drainer
    drainer.sleep = { duration in
      slept.withLock { $0.append(duration) }
      await Task.yield()
    }
    let log = DrainLog()
    try await drainer.drain(node: "n1") { log.append($0) }
    #expect(cluster.transport.writes.filter { $0.path.hasSuffix("/eviction") }.count == 3)
    #expect(slept.withLock { $0.filter { $0 == .seconds(5) }.count } == 2)
    let retries = log.lines.filter { $0.isError && $0.text.contains("will retry after 5s") }
    #expect(retries.count == 2)
    #expect(retries[0].text.contains("pods/\"a\" -n \"default\""))
  }

  @Test func countsAPodThatIsGoneWhenEvictedAsDone() async throws {
    let cluster = DrainCluster(pods: [DrainCluster.pod("a")], evictionAnswers: ["a": [404]])
    try await cluster.drainer.drain(node: "n1") { _ in }
    #expect(cluster.transport.writes.filter { $0.path.hasSuffix("/eviction") }.count == 1)
    #expect(cluster.annotation == nil)
  }

  @Test func skipsPodsOfDaemonSetsAndMirrorPods() async throws {
    let cluster = DrainCluster(pods: [
      DrainCluster.pod("ds-pod", owner: ("DaemonSet", "ds")),
      DrainCluster.pod("mirror", owner: nil, annotations: #""kubernetes.io/config.mirror":"abc""#),
      DrainCluster.pod("web"),
    ])
    let log = DrainLog()
    try await cluster.drainer.drain(node: "n1") { log.append($0) }
    let evicted = cluster.transport.writes.filter { $0.path.hasSuffix("/eviction") }.map(\.path)
    #expect(evicted.count == 1 && evicted[0].contains("/pods/web/"))
    #expect(log.lines.contains { $0.isError && $0.text == "WARNING: ignoring DaemonSet-managed Pods: default/ds-pod" })
  }

  @Test func deletesAPodWhoseDaemonSetIsMissingWithAWarning() async throws {
    let cluster = DrainCluster(pods: [DrainCluster.pod("orphan", owner: ("DaemonSet", "missing"))])
    let log = DrainLog()
    try await cluster.drainer.drain(node: "n1") { log.append($0) }
    #expect(cluster.transport.writes.filter { $0.path.hasSuffix("/eviction") }.count == 1)
    // kubectl keeps no warning for it: the later filters decide.
    #expect(!log.lines.contains { $0.text.hasPrefix("WARNING: ") })
    #expect(cluster.annotation == nil)
  }

  @Test func failsWhenTheDaemonSetCannotBeRead() async throws {
    let cluster = DrainCluster(pods: [DrainCluster.pod("orphan", owner: ("DaemonSet", "forbidden"))])
    do {
      try await cluster.drainer.drain(node: "n1") { _ in }
      Issue.record("The drain did not fail.")
    } catch let error as NodeDrainError {
      #expect(error.description.hasPrefix("error: unable to drain node \"n1\", aborting command..."))
    }
    #expect(cluster.transport.writes.filter { $0.path.hasSuffix("/eviction") }.isEmpty)
    #expect(cluster.annotation == nil)
  }

  @Test func warnsAboutUnmanagedPodsButDeletesThem() async throws {
    let cluster = DrainCluster(pods: [
      DrainCluster.pod("cache", volumes: #"{"name":"v","emptyDir":{}}"#),
      DrainCluster.pod("bare", owner: nil),
      DrainCluster.pod("done", owner: nil, phase: "Succeeded"),
    ])
    let log = DrainLog()
    try await cluster.drainer.drain(node: "n1") { log.append($0) }
    #expect(cluster.transport.writes.filter { $0.path.hasSuffix("/eviction") }.count == 3)
    let warning = try #require(log.lines.first { $0.text.hasPrefix("WARNING: ") })
    // As in kubectl, the last filter decides, so a pod with a controller gets no storage warning.
    #expect(!warning.text.contains("default/cache"))
    #expect(warning.text.contains("deleting Pods that declare no controller: default/bare"))
    #expect(!warning.text.contains("default/done"))
  }

  @Test func deletesThePodsWhenTheClusterHasNoEviction() async throws {
    let cluster = DrainCluster(pods: [DrainCluster.pod("a")], evictionSupported: false)
    try await cluster.drainer.drain(node: "n1") { _ in }
    #expect(cluster.transport.writes.contains { $0.method == "DELETE" && $0.path.contains("/pods/a") })
    #expect(!cluster.transport.writes.contains { $0.path.hasSuffix("/eviction") })
  }

  @Test func retriesAnEvictionInATerminatingNamespaceThatHasNoDeletionTimestamp() async throws {
    let cluster = DrainCluster(pods: [DrainCluster.pod("a")], terminatingNamespace: true)
    let slept = Mutex<[Duration]>([])
    var drainer = cluster.drainer
    drainer.sleep = { duration in
      slept.withLock { $0.append(duration) }
      await Task.yield()
    }
    try await drainer.drain(node: "n1") { _ in }
    #expect(cluster.transport.writes.filter { $0.path.hasSuffix("/eviction") }.count == 2)
    #expect(slept.withLock { $0.contains(.seconds(5)) })
  }

  @Test func waitsForAPodThatIsAlreadyDeletingInATerminatingNamespace() async throws {
    let pod = #"{"metadata":{"name":"a","namespace":"default","uid":"uid-a","deletionTimestamp":"2026-01-01T10:00:00Z"},"spec":{"nodeName":"n1"},"status":{"phase":"Running"}}"#
    let cluster = DrainCluster(pods: [pod], terminatingNamespace: true)
    try await cluster.drainer.drain(node: "n1") { _ in }
    #expect(cluster.transport.writes.filter { $0.path.hasSuffix("/eviction") }.count == 1)
  }

  @Test func readsAPodAgainInAStuckNamespaceAndWaitsOnceItIsDeleting() async throws {
    let cluster = DrainCluster(pods: [DrainCluster.pod("a")], stuckNamespace: true)
    let sleeps = Mutex(0)
    var drainer = cluster.drainer
    drainer.sleep = { _ in
      let count = sleeps.withLock { value -> Int in
        value += 1
        return value
      }
      if count == 2 { cluster.finish("a") }
      await Task.yield()
    }
    try await drainer.drain(node: "n1") { _ in }
    // The first eviction is refused; the pod is read again, shows its deletion timestamp, and the second
    // refusal ends the retries: the drain only waits.
    #expect(cluster.transport.writes.filter { $0.path.hasSuffix("/eviction") }.count == 2)
    #expect(sleeps.withLock { $0 } == 2)
  }

  @Test func failsAfterTheGlobalTimeout() async throws {
    let cluster = DrainCluster(pods: [DrainCluster.pod("a")], evictionAnswers: ["a": [429]])
    var drainer = cluster.drainer
    drainer.timeout = .zero
    do {
      try await drainer.drain(node: "n1") { _ in }
      Issue.record("The drain did not fail.")
    } catch let error as NodeDrainError {
      #expect(error.description.contains("global timeout reached"))
    }
    #expect(cluster.annotation == nil)
  }

  @Test func refusesANodeThatAnotherInstallationDrains() async {
    let cluster = DrainCluster(pods: [], annotation: "other")
    do {
      try await cluster.drainer.drain(node: "n1") { _ in }
      Issue.record("The drain did not fail.")
    } catch let error as NodeDrainError {
      #expect(error.description.contains("already being drained by another installation"))
    } catch {
      Issue.record("Unexpected error \(error)")
    }
    #expect(cluster.transport.writes.isEmpty)
  }

  @Test func refusesAnInvalidNodeName() async {
    let cluster = DrainCluster(pods: [])
    do {
      try await cluster.drainer.drain(node: "n1; rm") { _ in }
      Issue.record("The drain did not fail.")
    } catch let error as NodeDrainError {
      #expect(error.description == "Invalid node name.")
    } catch {
      Issue.record("Unexpected error \(error)")
    }
    #expect(cluster.transport.requests.isEmpty)
  }

  @Test func waitsUntilThePodIsGone() async throws {
    let cluster = DrainCluster(pods: [DrainCluster.pod("a")])
    let polls = Mutex(0)
    var drainer = cluster.drainer
    drainer.sleep = { _ in
      polls.withLock { $0 += 1 }
      await Task.yield()
    }
    try await drainer.drain(node: "n1") { _ in }
    // The fake cluster removes the pod when it is evicted, so the first look finds it gone.
    #expect(polls.withLock { $0 } == 0)
    let looks = cluster.transport.requests.filter { $0.method == "GET" && $0.path.contains("/pods/a") }
    #expect(looks.count == 1)
  }
}
