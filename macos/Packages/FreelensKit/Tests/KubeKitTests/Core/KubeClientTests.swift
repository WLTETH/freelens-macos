/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation
import Synchronization
import Testing

@testable import KubeKit

@Suite struct KubeClientTests {
  @Test func buildsPathsAndQueries() {
    let crd = KubeResource(group: "apps", version: "v1", plural: "deployments", kind: "Deployment", isNamespaced: true)

    #expect(pods.collectionPath() == "/api/v1/pods")
    #expect(pods.collectionPath(namespace: "kube-system") == "/api/v1/namespaces/kube-system/pods")
    #expect(crd.collectionPath(namespace: "a") == "/apis/apps/v1/namespaces/a/deployments")
    #expect(nodes.collectionPath(namespace: "ignored") == "/api/v1/nodes")
    #expect(pods.objectPath(name: "p", namespace: nil) == "/api/v1/namespaces/default/pods/p")
    #expect(nodes.objectPath(name: "n", namespace: "x") == "/api/v1/nodes/n")
    #expect(pods.objectPath(name: "a/b", namespace: "c d") == "/api/v1/namespaces/c%20d/pods/a%2Fb")

    let query = KubeQuery(
      limit: 5, resourceVersion: "7", labelSelector: ["a=b", "c"], fieldSelector: ["spec.nodeName=n"],
      timeoutSeconds: 600, watch: true)
    #expect(
      query.queryString
        == "limit=5&resourceVersion=7&labelSelector=a%3Db%2Cc&fieldSelector=spec.nodeName%3Dn&timeoutSeconds=600&watch=1")
  }

  @Test func listsOnePage() async throws {
    let transport = StubTransport(send: { request in
      #expect(request.path == "/api-kube/api/v1/namespaces/a/pods?limit=500")
      return KubeResponse(status: 200, body: listJSON([TestPod("x", namespace: "a")], version: "10"))
    })
    let list = try await KubeClient(transport: transport).list(TestPod.self, resource: pods, namespace: "a")

    #expect(list.items.map(\.name) == ["x"])
    #expect(list.resourceVersion == "10")
  }

  @Test func followsContinueTokensAndDropsTheResourceVersion() async throws {
    let transport = StubTransport(send: { request in
      switch request.path {
      case "/api-kube/api/v1/pods?limit=500&resourceVersion=3":
        return KubeResponse(status: 200, body: listJSON([TestPod("a")], version: "10", continue: "t1"))
      case "/api-kube/api/v1/pods?limit=500&continue=t1":
        return KubeResponse(status: 200, body: listJSON([TestPod("b")], version: "10", continue: "t2"))
      case "/api-kube/api/v1/pods?limit=500&continue=t2":
        return KubeResponse(status: 200, body: listJSON([TestPod("c")], version: "11"))
      default:
        Issue.record("unexpected \(request.path)")
        return KubeResponse(status: 500, body: Data())
      }
    })
    let list = try await KubeClient(transport: transport).list(
      TestPod.self, resource: pods, query: KubeQuery(resourceVersion: "3"))

    #expect(list.items.map(\.name) == ["a", "b", "c"])
    #expect(list.resourceVersion == "11")
  }

  @Test func callersLimitMakesOneRequest() async throws {
    let transport = StubTransport(send: { _ in
      KubeResponse(status: 200, body: listJSON([TestPod("a")], version: "1", continue: "more"))
    })
    let list = try await KubeClient(transport: transport).list(
      TestPod.self, resource: pods, query: KubeQuery(limit: 1))

    #expect(list.items.count == 1)
    #expect(transport.requests.count == 1)
  }

  @Test func readsNullItemsAsEmpty() async throws {
    let transport = StubTransport(send: { _ in
      KubeResponse(status: 200, body: Data(#"{"metadata":{"resourceVersion":"4"},"items":null}"#.utf8))
    })
    let list = try await KubeClient(transport: transport).list(TestPod.self, resource: pods)

    #expect(list.items.isEmpty)
    #expect(list.resourceVersion == "4")
  }

  @Test func startsAgainOnceWhenTheContinueTokenExpired() async throws {
    let calls = Mutex(0)
    let transport = StubTransport(send: { request in
      let call = calls.withLock { value -> Int in
        value += 1
        return value
      }
      if request.path.contains("continue=") && call == 2 {
        return KubeResponse(status: 410, body: statusJSON(code: 410, message: "expired"))
      }
      if request.path.contains("continue=") {
        return KubeResponse(status: 200, body: listJSON([TestPod("b")], version: "9"))
      }
      return KubeResponse(status: 200, body: listJSON([TestPod("a")], version: "8", continue: "t"))
    })
    let list = try await KubeClient(transport: transport).list(TestPod.self, resource: pods)

    #expect(list.items.map(\.name) == ["a", "b"])
    #expect(calls.withLock { $0 } == 4)
  }

  @Test func rejectsASecondExpiredContinueAndOtherFailures() async throws {
    let expired = StubTransport(send: { request in
      request.path.contains("continue=")
        ? KubeResponse(status: 410, body: statusJSON(code: 410, message: "gone"))
        : KubeResponse(status: 200, body: listJSON([TestPod("a")], version: "8", continue: "t"))
    })

    await #expect(throws: KubeError.status(KubeStatus(code: 410, message: "gone", status: "Failure"))) {
      try await KubeClient(transport: expired).list(TestPod.self, resource: pods)
    }

    let forbidden = StubTransport(send: { _ in KubeResponse(status: 403, body: statusJSON(code: 403)) })

    await #expect(throws: KubeError.status(KubeStatus(code: 403, status: "Failure"))) {
      try await KubeClient(transport: forbidden).list(TestPod.self, resource: pods)
    }

    let broken = StubTransport(send: { _ in KubeResponse(status: 502, body: Data("bad gateway".utf8)) })

    await #expect(throws: KubeError.http(502)) {
      try await KubeClient(transport: broken).list(TestPod.self, resource: pods)
    }
  }

  @Test func completesTheItemsOfAList() async throws {
    let transport = StubTransport(send: { _ in
      KubeResponse(
        status: 200,
        body: Data(
          #"{"kind":"PodList","apiVersion":"v1","metadata":{"resourceVersion":"3"},"items":[{"metadata":{"name":"a","namespace":"ns","uid":"u1"}},{"metadata":{"name":"b","namespace":"ns","uid":"u2","selfLink":"/own/link"}}]}"#
            .utf8))
    })
    let list = try await KubeClient(transport: transport).list(TestPod.self, resource: pods)

    #expect(list.items.map(\.kind) == ["Pod", "Pod"])
    #expect(list.items.map(\.apiVersion) == ["v1", "v1"])
    #expect(list.items.map(\.selfLink) == ["/api/v1/namespaces/ns/pods/a", "/own/link"])
  }

  @Test func skipsItemsWithoutMetadataInsteadOfFailingTheList() async throws {
    let transport = StubTransport(send: { _ in
      KubeResponse(
        status: 200,
        body: Data(
          #"{"apiVersion":"v1","metadata":{"resourceVersion":"3"},"items":[{"spec":{}},{"metadata":null},{"metadata":{"name":"a","uid":"u"}}]}"#
            .utf8))
    })
    let list = try await KubeClient(transport: transport).list(TestPod.self, resource: nodes)

    #expect(list.items.map(\.name) == ["a"])
    #expect(list.items.first?.selfLink == "/api/v1/nodes/a")
  }

  @Test func completesTheSelfLinkOfWatchEventsAndSingleObjects() async throws {
    let feed = WatchFeed()
    let transport = StubTransport(
      send: { _ in KubeResponse(status: 200, body: Data(TestPod("x", namespace: "a").json.utf8)) },
      stream: { _ in feed.response })
    let client = KubeClient(transport: transport)

    let pod = try await client.get(TestPod.self, resource: pods, name: "x", namespace: "a")
    #expect(pod.selfLink == "/api/v1/namespaces/a/pods/x")

    let events = try await client.watch(TestPod.self, resource: pods, resourceVersion: "1")
    feed.send(watchLine("ADDED", TestPod("y", namespace: "a")))
    for try await event in events {
      guard case .added(let added) = event else { continue }
      #expect(added.selfLink == "/api/v1/namespaces/a/pods/y")
      break
    }
  }

  @Test func getsAnObject() async throws {
    let transport = StubTransport(send: { request in
      #expect(request.path == "/api-kube/api/v1/namespaces/a/pods/x")
      return KubeResponse(status: 200, body: Data(TestPod("x", namespace: "a").json.utf8))
    })
    let pod = try await KubeClient(transport: transport).get(TestPod.self, resource: pods, name: "x", namespace: "a")

    #expect(pod.name == "x")
  }

  @Test func patchesWithTheContentTypeOfTheStrategy() async throws {
    let transport = StubTransport(send: { request in
      KubeResponse(status: 200, body: Data(TestPod("x").json.utf8))
    })
    let client = KubeClient(transport: transport)
    let body = Data("[]".utf8)

    for strategy in [KubePatchStrategy.json, .merge, .strategic] {
      _ = try await client.patch(TestPod.self, resource: pods, name: "x", body: body, strategy: strategy)
    }

    let requests = transport.requests
    #expect(requests.allSatisfy { $0.method == "PATCH" && $0.body == body })
    #expect(
      requests.map { $0.headers["Content-Type"] } == [
        "application/json-patch+json", "application/merge-patch+json", "application/strategic-merge-patch+json",
      ])
  }

  @Test func readsWatchEvents() async throws {
    let feed = WatchFeed()
    let transport = StubTransport(stream: { request in
      #expect(request.path == "/api-kube/api/v1/pods?resourceVersion=5&timeoutSeconds=600&watch=1")
      return feed.response
    })
    let events = try await KubeClient(transport: transport).watch(
      TestPod.self, resource: pods, resourceVersion: "5")

    feed.send(watchLine("ADDED", TestPod("a")))
    feed.send(Data("not json".utf8))
    feed.send(Data(#"{"type":"BOOKMARK","object":{"metadata":{"resourceVersion":"8"}}}"#.utf8))
    feed.send(watchLine("MODIFIED", TestPod("a", version: "9")))
    feed.send(watchLine("DELETED", TestPod("a", version: "10")))
    feed.finish()

    var seen: [String] = []
    for try await event in events {
      switch event {
      case .added(let pod): seen.append("added \(pod.name)")
      case .modified(let pod): seen.append("modified \(pod.resourceVersion ?? "")")
      case .deleted(let pod): seen.append("deleted \(pod.resourceVersion ?? "")")
      case .bookmark(let version): seen.append("bookmark \(version)")
      }
    }

    #expect(seen == ["added a", "bookmark 8", "modified 9", "deleted 10"])
  }

  @Test func throwsTheStatusOfAnErrorEvent() async throws {
    let feed = WatchFeed()
    let transport = StubTransport(stream: { _ in feed.response })
    let events = try await KubeClient(transport: transport).watch(TestPod.self, resource: pods, resourceVersion: "5")

    feed.send(Data(#"{"type":"ERROR","object":{"kind":"Status","apiVersion":"v1","code":410,"message":"too old"}}"#.utf8))

    await #expect(throws: KubeError.status(KubeStatus(code: 410, message: "too old"))) {
      for try await _ in events {}
    }
  }

  @Test func throwsAnHTTPErrorOfAWatch() async throws {
    let feed = WatchFeed(status: 404)
    feed.send(statusJSON(code: 404))
    feed.finish()
    let transport = StubTransport(stream: { _ in feed.response })

    await #expect(throws: KubeError.http(404)) {
      _ = try await KubeClient(transport: transport).watch(TestPod.self, resource: pods, resourceVersion: "5")
    }
  }
}
