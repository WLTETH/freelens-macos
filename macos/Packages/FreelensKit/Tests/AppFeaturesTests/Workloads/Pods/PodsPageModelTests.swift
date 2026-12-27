/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation
import KubeKit
import SidecarClient
import Testing

@testable import AppFeatures

@MainActor
@Suite struct PodsPageModelTests {
  @Test func addsUpTheUsageOfTheContainersOfThePod() {
    let pod = PodFixtures.pod("web", spec: ["containers": [PodFixtures.container("app"), PodFixtures.container("side")]])
    let metrics = PodFixtures.podMetrics("web", containers: [("app", "500m", "1Gi"), ("side", "250m", "512Mi")])
    let usage = PodsPageModel.usage(of: pod, metrics: metrics)
    #expect(usage.cpu == 0.75)
    #expect(usage.memory == 1.5 * 1024 * 1024 * 1024)
  }

  @Test func countsAContainerWithoutAMetricAsZero() {
    let pod = PodFixtures.pod("web", spec: ["containers": [PodFixtures.container("app"), PodFixtures.container("side")]])
    let usage = PodsPageModel.usage(of: pod, metrics: PodFixtures.podMetrics("web", containers: [("app", "1", "1Ki")]))
    #expect(usage.cpu == 1)
    #expect(usage.memory == 1024)
  }

  @Test func hasNoUsageWithoutMetricsForThePod() {
    let usage = PodsPageModel.usage(of: PodFixtures.pod("web"), metrics: nil)
    #expect(usage.cpu.isNaN)
    #expect(usage.memory.isNaN)
  }

  @Test func keepsTheLatestWarningOfEachObject() {
    func event(_ name: String, uid: String, type: String, message: String, last: String?) -> KubeEvent {
      ResourceKitFixtures.event(
        name: name, involved: ("Pod", "p", uid), type: type, lastTimestamp: last).withMessage(message)
    }
    let events = [
      event("a", uid: "u1", type: "Warning", message: "old", last: "2026-01-01T10:00:00Z"),
      event("b", uid: "u1", type: "Warning", message: "new", last: "2026-01-01T11:00:00Z"),
      event("c", uid: "u1", type: "Normal", message: "normal", last: "2026-01-01T12:00:00Z"),
      event("d", uid: "u2", type: "Warning", message: "first", last: "2026-01-01T09:00:00Z"),
      event("e", uid: "u2", type: "Warning", message: "tie", last: "2026-01-01T09:00:00Z"),
    ]
    #expect(PodsPageModel.latestWarnings(in: events) == ["u1": "new", "u2": "first"])
  }

  @Test func showsTheWarningOfAPodWithIssuesOnly() async {
    let model = PodsPageModel()
    let session = ResourceKitFixtures.session(
      transport: RecordingTransport(lists: { path in
        path.hasSuffix("/events")
          ? #"{"apiVersion":"v1","kind":"Event","metadata":{"name":"e","namespace":"default","uid":"e1","creationTimestamp":"2026-01-01T10:00:00Z"},"involvedObject":{"uid":"uid-bad","kind":"Pod","name":"bad"},"type":"Warning","message":"failed to pull"}"#
          : ""
      }))
    let task = Task { await model.runEvents(session: session) }
    await waitUntil { model.warnings["uid-bad"] != nil }
    let bad = PodFixtures.pod("bad", status: ["phase": "Pending"])
    #expect(model.warning(of: bad) == "failed to pull")
    // A running ready pod shows none, even when it has a warning event.
    let good = PodFixtures.pod("bad", status: ["phase": "Running", "conditions": [PodFixtures.readyCondition()]])
    #expect(model.warning(of: good) == nil)
    task.cancel()
    session.stop()
  }

  @Test func loadsTheMetricsOfTheWholeCluster() async {
    let transport = RecordingTransport(lists: { path in
      path.hasSuffix("/metrics.k8s.io/v1beta1/pods")
        ? #"{"apiVersion":"metrics.k8s.io/v1beta1","kind":"PodMetrics","metadata":{"name":"web","namespace":"default"},"containers":[{"name":"app","usage":{"cpu":"100m","memory":"64Mi"}}]}"#
        : ""
    })
    let session = ResourceKitFixtures.session(transport: transport)
    let model = PodsPageModel()
    await model.loadMetrics(session: session)
    #expect(transport.paths().contains("/apis/metrics.k8s.io/v1beta1/pods"))
    let pod = PodFixtures.pod("web", spec: ["containers": [PodFixtures.container("app")]])
    #expect(model.usage(of: pod) == PodUsage(cpu: 0.1, memory: 64 * 1024 * 1024))
    session.stop()
  }

  @Test func refreshesEveryTenSecondsWhileTheClusterAnswers() {
    let session = ResourceKitFixtures.session()
    #expect(PodsPageModel().refreshSeconds(session: session) == 10)
  }
}

extension KubeEvent {
  fileprivate func withMessage(_ message: String) -> KubeEvent {
    var copy = self
    copy.message = message
    return copy
  }
}
