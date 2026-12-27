
import Foundation
import Synchronization
import Testing

@testable import KubeKit

/// A reconnect policy that does not wait, and counts.
final class CountingReconnect: WatchReconnect {
  private let state = Mutex((failures: [Int](), connected: 0))

  var failures: [Int] { state.withLock { $0.failures } }
  var connected: Int { state.withLock { $0.connected } }

  func wait(failures: Int) async throws {
    state.withLock { $0.failures.append(failures) }
    try await Task.sleep(for: .milliseconds(1))
  }

  func connected() async { state.withLock { $0.connected += 1 } }
}

let fastOptions = KubeObjectStore<TestPod>.Options(
  flushDelay: .zero, restartDelay: .milliseconds(5), reloadDelay: .milliseconds(5))

/// Serves the pages of a list of `count` pods, `pageSize` to a page, all in one namespace.
func pagedPods(count: Int, namespace: String = "default", version: String = "100") -> StubTransport.Send {
  let pageSize = KubeClient.listPageSize
  return { request in
    let start = request.path.range(of: "continue=p").flatMap { Int(request.path[$0.upperBound...]) } ?? 0
    let end = min(start + pageSize, count)
    let items = (start..<end).map { TestPod("pod-\($0)", namespace: namespace) }
    return KubeResponse(
      status: 200, body: listJSON(items, version: version, continue: end < count ? "p\(end)" : nil))
  }
}

@Suite struct KubeObjectStoreTests {
  func store(
    _ transport: StubTransport, resource: KubeResource = pods,
    filter: NamespaceFilter = NamespaceFilter(allNamespaces: ["default", "other"]),
    reconnect: any WatchReconnect = CountingReconnect()
  ) -> KubeObjectStore<TestPod> {
    KubeObjectStore(
      client: KubeClient(transport: transport), resource: resource, filter: filter, options: fastOptions,
      reconnect: reconnect)
  }

  // MARK: Large stores

  @Test func loadsAStoreOfMoreThan50000ItemsAndKeepsThemAfterAWatchEvent() async throws {
    let feed = WatchFeed()
    let transport = StubTransport(send: pagedPods(count: 51_000), stream: { _ in feed.response })
    let store = store(transport)

    let listed = await store.loadAll()
    #expect(listed?.count == 51_000)
    #expect(await store.snapshot.items.count == 51_000)

    let subscription = await store.subscribe()
    feed.send(watchLine("ADDED", TestPod("new-pod", version: "101")))
    #expect(await eventually { await store.snapshot.items.count == 51_001 })

    // The TypeScript store once cut a store to its last 50,000 items at this point.
    feed.send(watchLine("MODIFIED", TestPod("pod-1", version: "102")))
    feed.send(watchLine("DELETED", TestPod("pod-2", version: "103")))
    #expect(await eventually { await store.item(id: "uid-default-pod-2") == nil })
    #expect(await store.snapshot.items.count == 51_000)
    #expect(await store.item(id: "uid-default-pod-1")?.resourceVersion == "102")
    subscription.cancel()
  }

  @Test func loadsAListOfMoreThan125000ObjectsOfANamespace() async throws {
    let transport = StubTransport(send: pagedPods(count: 126_000))
    let store = store(transport)

    let listed = await store.loadAll(namespaces: ["default"])

    #expect(listed?.count == 126_000)
    #expect(await store.snapshot.items.count == 126_000)
    #expect(await store.snapshot.isLoaded)
  }

  // MARK: Loading

  @Test func sortsByNameAndSetsTheFlags() async throws {
    let transport = StubTransport(send: { _ in
      KubeResponse(status: 200, body: listJSON([TestPod("b"), TestPod("a"), TestPod("c")], version: "1"))
    })
    let store = store(transport)

    #expect(await store.snapshot.isLoaded == false)
    await store.loadAll()
    let snapshot = await store.snapshot

    #expect(snapshot.items.map(\.name) == ["a", "b", "c"])
    #expect(snapshot.isLoaded && !snapshot.isLoading && !snapshot.failedLoading)
  }

  @Test func listsEachSelectedNamespaceAndMergesTheRest() async throws {
    let transport = StubTransport(send: { request in
      let namespace = request.path.contains("/namespaces/a/") ? "a" : "b"
      return KubeResponse(status: 200, body: listJSON([TestPod("\(namespace)-1", namespace: namespace)], version: "1"))
    })
    let filter = NamespaceFilter(allNamespaces: ["a", "b", "c"], selectedNamespaces: ["a", "b"])
    let store = store(transport, filter: filter)

    await store.loadAll()
    #expect(await store.snapshot.items.map(\.name) == ["a-1", "b-1"])
    #expect(transport.requests.count == 2)

    // Reloading one namespace keeps the other's items.
    await store.loadAll(namespaces: ["a"])
    #expect(await store.snapshot.items.map(\.name) == ["a-1", "b-1"])
    #expect(transport.requests.count == 3)
  }

  @Test func listsOnceWhenAllNamespacesAreSelected() async throws {
    let transport = StubTransport(send: { _ in
      KubeResponse(status: 200, body: listJSON([TestPod("x", namespace: "a")], version: "1"))
    })
    let filter = NamespaceFilter(allNamespaces: ["a", "b"], selectedNamespaces: ["a", "b"])
    let store = store(transport, filter: filter)

    await store.loadAll()

    #expect(transport.requests.map(\.path) == ["/api-kube/api/v1/pods?limit=500"])
  }

  @Test func filtersContextItemsByNamespace() async throws {
    let transport = StubTransport(send: { _ in
      KubeResponse(
        status: 200,
        body: listJSON(
          [TestPod("x", namespace: "a"), TestPod("y", namespace: "b"), TestPod("z", namespace: nil)], version: "1"))
    })
    let store = store(transport, filter: NamespaceFilter(allNamespaces: ["a", "b"]))
    await store.loadAll()

    #expect(await store.contextItems.map(\.name) == ["x", "y", "z"])

    await store.setFilter(NamespaceFilter(allNamespaces: ["a", "b"], selectedNamespaces: ["a"]))
    #expect(await store.contextItems.map(\.name) == ["x", "z"])
  }

  @Test func reportsAFailureToOnLoadFailureAndClearsTheItems() async throws {
    let fail = Mutex(false)
    let transport = StubTransport(send: { _ in
      fail.withLock { $0 }
        ? KubeResponse(status: 500, body: Data())
        : KubeResponse(status: 200, body: listJSON([TestPod("a")], version: "1"))
    })
    let store = store(transport)
    await store.loadAll()
    fail.withLock { $0 = true }

    let failures = Mutex(0)
    let result = await store.loadAll(onLoadFailure: { _ in failures.withLock { $0 += 1 } })

    #expect(result == [])
    #expect(failures.withLock { $0 } == 1)
    #expect(await store.snapshot.items.isEmpty)
  }

  @Test func marksAFailedLoadAndResets() async throws {
    let transport = StubTransport(send: { _ in KubeResponse(status: 500, body: Data()) })
    let store = store(transport)

    #expect(await store.loadAll() == nil)
    let snapshot = await store.snapshot
    #expect(snapshot.failedLoading && !snapshot.isLoaded && !snapshot.isLoading)
  }

  @Test func aCancelledLoadChangesNothing() async throws {
    let transport = StubTransport(send: { _ in
      try await Task.sleep(for: .seconds(30))
      return KubeResponse(status: 200, body: listJSON([], version: "1"))
    })
    let store = store(transport)

    let load = Task { await store.loadAll() }
    try await Task.sleep(for: .milliseconds(50))
    load.cancel()

    #expect(await load.value == nil)
    let snapshot = await store.snapshot
    #expect(!snapshot.failedLoading && !snapshot.isLoading)
  }

  @Test func reloadAllDoesNothingOnceLoaded() async throws {
    let transport = StubTransport(send: { _ in KubeResponse(status: 200, body: listJSON([], version: "1")) })
    let store = store(transport)

    #expect(await store.reloadAll() != nil)
    #expect(await store.reloadAll() == nil)
    #expect(await store.reloadAll(force: true) != nil)
  }

  // MARK: Get and patch

  @Test func loadsAMissingObjectAndPatchesIt() async throws {
    let transport = StubTransport(send: { request in
      if request.method == "PATCH" {
        return KubeResponse(status: 200, body: Data(TestPod("x", version: "2").json.utf8))
      }
      return KubeResponse(status: 200, body: Data(TestPod("x", version: "1").json.utf8))
    })
    let store = store(transport)

    let loaded = try await store.load(name: "x", namespace: "default")
    #expect(loaded.resourceVersion == "1")
    #expect(await store.snapshot.items.count == 1)

    _ = try await store.load(name: "x", namespace: "default")
    #expect(transport.requests.count == 1)

    let patched = try await store.patch(loaded, body: Data("[]".utf8))
    #expect(patched.resourceVersion == "2")
    #expect(await store.snapshot.items.map(\.resourceVersion) == ["2"])
  }

  // MARK: Watching

  @Test func watchesFromTheResourceVersionOfTheList() async throws {
    let feed = WatchFeed()
    let reconnect = CountingReconnect()
    let transport = StubTransport(
      send: { _ in KubeResponse(status: 200, body: listJSON([TestPod("a")], version: "42")) },
      stream: { _ in feed.response })
    let store = store(transport, reconnect: reconnect)
    await store.loadAll()

    let subscription = await store.subscribe()
    feed.send(watchLine("ADDED", TestPod("b", version: "43")))

    #expect(await eventually { await store.snapshot.items.count == 2 })
    #expect(transport.requests.last?.path == "/api-kube/api/v1/pods?resourceVersion=42&timeoutSeconds=600&watch=1")
    #expect(reconnect.connected == 1)
    subscription.cancel()
  }

  @Test func ignoresAReplayedEventAndSortsAfterANameChange() async throws {
    let feed = WatchFeed()
    let transport = StubTransport(
      send: { _ in KubeResponse(status: 200, body: listJSON([TestPod("a"), TestPod("b")], version: "1")) },
      stream: { _ in feed.response })
    let store = store(transport)
    await store.loadAll()
    let generation = await store.snapshot.generation

    let subscription = await store.subscribe()
    feed.send(watchLine("MODIFIED", TestPod("a", version: "1")))
    feed.send(watchLine("ADDED", TestPod("0", version: "5")))

    #expect(await eventually { await store.snapshot.items.count == 3 })
    #expect(await store.snapshot.items.map(\.name) == ["0", "a", "b"])
    #expect(await store.snapshot.generation > generation)
    subscription.cancel()
  }

  @Test func reconnectsAfterAFailureAndWatchesFromTheLatestVersion() async throws {
    let feeds = Mutex<[WatchFeed]>([WatchFeed(), WatchFeed()])
    let reconnect = CountingReconnect()
    let transport = StubTransport(
      send: { _ in KubeResponse(status: 200, body: listJSON([TestPod("a")], version: "1")) },
      stream: { _ in feeds.withLock { $0.removeFirst() }.response })
    let store = store(transport, reconnect: reconnect)
    await store.loadAll()
    let first = feeds.withLock { $0[0] }
    let second = feeds.withLock { $0[1] }

    let subscription = await store.subscribe()
    first.send(watchLine("ADDED", TestPod("b", version: "7")))
    #expect(await eventually { await store.snapshot.items.count == 2 })

    first.finish(throwing: URLError(.networkConnectionLost))
    #expect(await eventually { transport.requests.filter { $0.path.contains("watch=1") }.count == 2 })
    #expect(transport.requests.last?.path.contains("resourceVersion=7") == true)
    // A stream that breaks after it connected is the end of the stream, not a failure.
    #expect(reconnect.failures.isEmpty)

    second.send(watchLine("ADDED", TestPod("c", version: "8")))
    #expect(await eventually { await store.snapshot.items.count == 3 })
    subscription.cancel()
  }

  @Test func startsAgainWhenTheServerClosesTheStream() async throws {
    let feeds = Mutex<[WatchFeed]>([WatchFeed(), WatchFeed()])
    let transport = StubTransport(
      send: { _ in KubeResponse(status: 200, body: listJSON([], version: "1")) },
      stream: { _ in feeds.withLock { $0.removeFirst() }.response })
    let store = store(transport)
    await store.loadAll()
    let first = feeds.withLock { $0[0] }

    let subscription = await store.subscribe()
    #expect(await eventually { transport.requests.count == 2 })
    first.finish()

    #expect(await eventually { transport.requests.filter { $0.path.contains("watch=1") }.count == 2 })
    subscription.cancel()
  }

  @Test func reloadsAfterGoneAndWatchesFromTheNewVersion() async throws {
    let lists = Mutex(0)
    let feeds = Mutex<[WatchFeed]>([WatchFeed(), WatchFeed()])
    let transport = StubTransport(
      send: { _ in
        let version = lists.withLock { value -> Int in
          value += 1
          return value
        }
        return KubeResponse(status: 200, body: listJSON([TestPod("p\(version)")], version: "v\(version)"))
      },
      stream: { _ in feeds.withLock { $0.removeFirst() }.response })
    let store = store(transport)
    await store.loadAll()
    let first = feeds.withLock { $0[0] }

    let subscription = await store.subscribe()
    first.send(Data(#"{"type":"ERROR","object":{"kind":"Status","apiVersion":"v1","code":410,"message":"gone"}}"#.utf8))

    #expect(await eventually { transport.requests.filter { $0.path.contains("watch=1") }.count == 2 })
    #expect(transport.requests.last?.path.contains("resourceVersion=v2") == true)
    // A cluster-wide reload replaces the items.
    #expect(await store.snapshot.items.map(\.name) == ["p2"])
    subscription.cancel()
  }

  @Test func doesNotRetryWhenTheApiHasGone() async throws {
    let transport = StubTransport(
      send: { _ in KubeResponse(status: 200, body: listJSON([], version: "1")) },
      stream: { _ in
        let feed = WatchFeed(status: 404)
        feed.send(statusJSON(code: 404))
        feed.finish()
        return feed.response
      })
    let reconnect = CountingReconnect()
    let store = store(transport, reconnect: reconnect)
    await store.loadAll()

    let subscription = await store.subscribe()
    // The watch starts in a task of its own, so wait for its first request instead of a
    // fixed time after `subscribe`: on a busy machine the task may not have run by then.
    #expect(await eventually { transport.requests.filter { $0.path.contains("watch=1") }.count == 1 })
    // A retry would follow within a few milliseconds (restart delay 5 ms, reconnect wait 1 ms).
    try await Task.sleep(for: .milliseconds(300))
    subscription.cancel()

    #expect(transport.requests.filter { $0.path.contains("watch=1") }.count == 1)
    #expect(reconnect.failures.isEmpty)
  }

  @Test func retriesAnErrorEventOf404Or401AndAnHTTP410() async throws {
    for (httpStatus, event) in [
      (200, #"{"type":"ERROR","object":{"kind":"Status","apiVersion":"v1","code":404,"message":"x"}}"#),
      (200, #"{"type":"ERROR","object":{"kind":"Status","apiVersion":"v1","code":401,"message":"x"}}"#),
      (410, ""),
      (500, ""),
    ] {
      let connections = Mutex(0)
      let lists = Mutex(0)
      let reconnect = CountingReconnect()
      let transport = StubTransport(
        send: { _ in
          lists.withLock { $0 += 1 }
          return KubeResponse(status: 200, body: listJSON([], version: "1"))
        },
        stream: { _ in
          connections.withLock { $0 += 1 }
          let feed = WatchFeed(status: httpStatus)
          if !event.isEmpty { feed.send(Data(event.utf8)) }
          return feed.response
        })
      let store = store(transport, reconnect: reconnect)
      await store.loadAll()

      let subscription = await store.subscribe()
      #expect(await eventually { connections.withLock { $0 } >= 2 })
      subscription.cancel()

      // Retried after a wait, and no reload.
      #expect(reconnect.failures.first == 1)
      #expect(lists.withLock { $0 } == 1)
    }
  }

  @Test func restartsAfterTheDelayWithoutCountingAFailureWhenTheStreamBreaks() async throws {
    let connections = Mutex(0)
    let reconnect = CountingReconnect()
    let transport = StubTransport(
      send: { _ in KubeResponse(status: 200, body: listJSON([], version: "1")) },
      stream: { _ in
        connections.withLock { $0 += 1 }
        let feed = WatchFeed()
        feed.finish(throwing: URLError(.networkConnectionLost))
        return feed.response
      })
    let store = store(transport, reconnect: reconnect)
    await store.loadAll()

    let subscription = await store.subscribe()
    #expect(await eventually { connections.withLock { $0 } >= 3 })
    subscription.cancel()

    #expect(reconnect.failures.isEmpty)
  }

  @Test func watchesEachLoadedNamespace() async throws {
    let transport = StubTransport(
      send: { request in
        KubeResponse(status: 200, body: listJSON([], version: request.path.contains("/a/") ? "1" : "2"))
      },
      stream: { _ in WatchFeed().response })
    let filter = NamespaceFilter(allNamespaces: ["a", "b", "c"], selectedNamespaces: ["a", "b"])
    let store = store(transport, filter: filter)
    await store.loadAll()

    let subscription = await store.subscribe()
    #expect(await eventually { transport.requests.filter { $0.path.contains("watch=1") }.count == 2 })

    let paths = transport.requests.map(\.path).filter { $0.contains("watch=1") }.sorted()
    #expect(paths[0].hasPrefix("/api-kube/api/v1/namespaces/a/pods"))
    #expect(paths[1].hasPrefix("/api-kube/api/v1/namespaces/b/pods"))
    subscription.cancel()
  }

  @Test func watchesAClusterScopedResource() async throws {
    let feed = WatchFeed()
    let transport = StubTransport(
      send: { _ in KubeResponse(status: 200, body: listJSON([], version: "5")) }, stream: { _ in feed.response })
    let store = store(transport, resource: nodes)
    await store.loadAll()

    let subscription = await store.subscribe()
    feed.send(watchLine("ADDED", TestPod("n1", namespace: nil, version: "6")))

    #expect(await eventually { await store.snapshot.items.count == 1 })
    #expect(transport.requests.last?.path.hasPrefix("/api-kube/api/v1/nodes?resourceVersion=5") == true)
    subscription.cancel()
  }

  @Test func stopWatchingEndsAndRefusesWatches() async throws {
    let transport = StubTransport(
      send: { _ in KubeResponse(status: 200, body: listJSON([], version: "1")) }, stream: { _ in WatchFeed().response })
    let store = store(transport)
    await store.loadAll()

    _ = await store.subscribe()
    #expect(await eventually { transport.requests.count == 2 })
    await store.stopWatching()
    _ = await store.subscribe()
    try await Task.sleep(for: .milliseconds(50))

    #expect(transport.requests.count == 2)
  }

  @Test func publishesSnapshots() async throws {
    let transport = StubTransport(send: { _ in KubeResponse(status: 200, body: listJSON([TestPod("a")], version: "1")) })
    let store = store(transport)
    var updates = await store.updates().makeAsyncIterator()

    #expect(await updates.next()?.isLoaded == false)
    await store.loadAll()

    var loaded = false
    while let snapshot = await updates.next() {
      if snapshot.isLoaded && !snapshot.isLoading {
        loaded = snapshot.items.count == 1
        break
      }
    }
    #expect(loaded)
  }
}

@Suite struct DefaultOrderTests {
  func sorted(_ names: [String]) -> [String] {
    names.map { TestPod($0) }.stableSorted(by: defaultKubeOrder).map(\.name)
  }

  @Test func ordersNamesNaturallyInEnglish() {
    #expect(sorted(["web-10", "web-9", "web-100", "web-1"]) == ["web-1", "web-9", "web-10", "web-100"])
    #expect(sorted(["Zeta", "alpha", "Beta"]) == ["alpha", "Beta", "Zeta"])
  }

  @Test func holdsEqualNamesInTheirOrder() {
    let items = [
      TestPod("same", namespace: "z"), TestPod("same", namespace: "a"), TestPod("other", namespace: "m"),
    ]

    // No namespace or uid tie-break: the stable sort keeps the input order.
    #expect(items.stableSorted(by: defaultKubeOrder).compactMap(\.namespace) == ["m", "z", "a"])
  }

  @Test func ordersNamesTheCollationHoldsEqualByCodePoint() {
    #expect(sorted(["name1", "name01"]) == ["name01", "name1"])
  }
}

@Suite struct KubeObjectStoreLookupTests {
  func loaded() async -> KubeObjectStore<TestPod> {
    let owner = KubeOwnerReference(apiVersion: "apps/v1", kind: "ReplicaSet", name: "rs", uid: "o")
    let items = [
      TestPod("a", namespace: "x", labels: ["app": "web", "tier": "front"], owners: [owner]),
      TestPod("b", namespace: "y", labels: ["app": "web"]),
      TestPod("c", namespace: "x", labels: ["app": "db"], owners: [KubeOwnerReference(kind: "ReplicaSet", name: "other")]),
      TestPod("d", namespace: nil),
    ]
    let transport = StubTransport(send: { _ in KubeResponse(status: 200, body: listJSON(items, version: "1")) })
    let store = KubeObjectStore<TestPod>(
      client: KubeClient(transport: transport), resource: pods,
      filter: NamespaceFilter(allNamespaces: ["x", "y"], selectedNamespaces: ["x"]), options: fastOptions)
    await store.loadAll()
    return store
  }

  @Test func looksUpByIdPathAndName() async {
    let store = await loaded()

    #expect(await store.item(id: "uid-x-a")?.name == "a")
    #expect(await store.item(path: "/api/v1/namespaces/y/pods/b")?.name == "b")
    #expect(await store.item(path: "/nope") == nil)
    #expect(await store.item(name: "c")?.namespace == "x")
    #expect(await store.item(name: "c", namespace: "y") == nil)
  }

  @Test func selectsByNamespace() async {
    let store = await loaded()

    #expect(await store.items(inNamespaces: ["x"]).map(\.name) == ["a", "c"])
    #expect(await store.items(inNamespaces: []).count == 4)
    #expect(await store.items(inNamespaces: [], strict: true).isEmpty)
    // A cluster-wide item is in no namespace.
    #expect(await store.items(inNamespaces: ["x", "y"]).map(\.name) == ["a", "b", "c"])
    #expect(await store.totalCount == 3)
  }

  @Test func selectsByLabel() async {
    let store = await loaded()

    #expect(await store.items(withLabels: ["app=web"]).map(\.name) == ["a", "b"])
    #expect(await store.items(withLabels: ["app=web", "tier=front"]).map(\.name) == ["a"])
    #expect(await store.items(withLabels: ["app": "db"]).map(\.name) == ["c"])
    #expect(await store.items(withLabels: ["app": "none"]).isEmpty)
  }

  @Test func selectsByOwnerReference() async {
    let store = await loaded()

    #expect(await store.items(ownedByKind: "ReplicaSet", name: "rs", namespace: "x").map(\.name) == ["a"])
    #expect(await store.items(ownedByKind: "ReplicaSet", name: "rs", namespace: "x", apiVersion: "v1").isEmpty)
    #expect(await store.items(ownedByKind: "ReplicaSet", name: "other", namespace: "x").map(\.name) == ["c"])
    #expect(await store.items(ownedByKind: "ReplicaSet", name: "rs", namespace: "y").isEmpty)
  }

  @Test func keepsASelection() async {
    let store = await loaded()
    let items = await store.snapshot.items

    #expect(await store.isSelectedAll() == false)
    await store.select(items[0])
    #expect(await store.isSelected(items[0]))
    #expect(await store.selectedItems.map(\.name) == ["a"])
    #expect(await store.snapshot.selectedIds == [items[0].id])

    await store.toggleSelectionAll()
    #expect(await store.isSelectedAll())
    await store.toggleSelectionAll()
    #expect(await store.selectedItems.isEmpty)

    await store.toggleSelection(items[1])
    await store.unselect(items[1])
    await store.select(items[2])
    await store.resetSelection()
    #expect(await store.snapshot.selectedIds.isEmpty)
  }
}
