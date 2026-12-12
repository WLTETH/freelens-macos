/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation

/// The state of a store at one moment.
public struct KubeStoreSnapshot<T: KubeObject>: Sendable {
  public var items: [T]
  public var isLoading: Bool
  public var isLoaded: Bool
  public var failedLoading: Bool
  /// Grows with every change of the items.
  public var generation: Int
}

/// Ends a watch started by `KubeObjectStore.subscribe`.
public final class KubeSubscription: Sendable {
  private let task: Task<Void, Never>?

  init(task: Task<Void, Never>?) { self.task = task }

  public func cancel() { task?.cancel() }
}

/// The objects of one kind in a cluster, kept current by a watch. Mirrors
/// `KubeObjectStore` of `packages/core`: `loadAll` lists, `subscribe` watches, and the
/// events of a watch are collected and applied together.
///
/// The store keeps every object it is given, however many. The TypeScript store once cut
/// them to the last 50,000 after a watch event; that was a bug, not a limit.
public actor KubeObjectStore<T: KubeObject> {
  public struct Options: Sendable {
    /// Passed to the list as `limit`: the list then makes one request and returns one page.
    public var limit: Int?
    /// How long the events of a watch are collected before they are applied.
    public var flushDelay: Duration
    /// The pause before a watch whose stream ended without an error starts again.
    public var restartDelay: Duration
    /// The pause before a watch reloads after a 410.
    public var reloadDelay: Duration
    /// The `timeoutSeconds` of a watch request.
    public var watchTimeoutSeconds: Int

    public init(
      limit: Int? = nil, flushDelay: Duration = .seconds(1), restartDelay: Duration = .seconds(1),
      reloadDelay: Duration = .seconds(1), watchTimeoutSeconds: Int = 600
    ) {
      self.limit = limit
      self.flushDelay = flushDelay
      self.restartDelay = restartDelay
      self.reloadDelay = reloadDelay
      self.watchTimeoutSeconds = watchTimeoutSeconds
    }
  }

  public let resource: KubeResource
  private let client: KubeClient
  private let options: Options
  private let reconnect: any WatchReconnect
  private let sleep: @Sendable (Duration) async throws -> Void
  private let order: @Sendable (T, T) -> Bool

  private var filter: NamespaceFilter

  // The items in order, with a hole for each one a flush deleted until the flush ends.
  private var items: [T] = []
  private var indexByUID: [String: Int] = [:]
  private var generation = 0
  private var isLoading = false
  private var isLoaded = false
  private var failedLoading = false
  private var loadedNamespaces: [String]?
  private var resourceVersions: [String: String] = [:]
  private var pending: [(namespace: String, event: WatchEvent<T>)] = []
  private var flushTask: Task<Void, Never>?
  private var watchTasks: [UUID: Task<Void, Never>] = [:]
  private var isStopped = false
  private var observers: [UUID: AsyncStream<KubeStoreSnapshot<T>>.Continuation] = [:]

  public init(
    client: KubeClient, resource: KubeResource, filter: NamespaceFilter = NamespaceFilter(),
    options: Options = Options(), reconnect: any WatchReconnect = BackoffWatchReconnect(),
    sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) },
    order: @escaping @Sendable (T, T) -> Bool = { defaultKubeOrder($0, $1) }
  ) {
    self.client = client
    self.resource = resource
    self.filter = filter
    self.options = options
    self.reconnect = reconnect
    self.sleep = sleep
    self.order = order
  }

  // MARK: Reading

  public var snapshot: KubeStoreSnapshot<T> {
    KubeStoreSnapshot(
      items: items, isLoading: isLoading, isLoaded: isLoaded, failedLoading: failedLoading, generation: generation)
  }

  /// The items of the selected namespaces, and the cluster-wide ones.
  public var contextItems: [T] { filter.filter(items) }

  public func setFilter(_ filter: NamespaceFilter) {
    self.filter = filter
    publish()
  }

  public func item(id: String) -> T? { indexByUID[id].map { items[$0] } }

  public func item(name: String, namespace: String? = nil) -> T? {
    items.first { $0.name == name && (namespace.map { $0.isEmpty } ?? true || $0.namespace == namespace) }
  }

  /// A stream of snapshots: one now, then one after each change. A reader that is slower than
  /// the changes gets the latest snapshot only.
  public func updates() -> AsyncStream<KubeStoreSnapshot<T>> {
    let (stream, continuation) = AsyncStream<KubeStoreSnapshot<T>>.makeStream(bufferingPolicy: .bufferingNewest(1))
    let id = UUID()
    observers[id] = continuation
    continuation.onTermination = { [weak self] _ in
      Task { await self?.removeObserver(id) }
    }
    continuation.yield(snapshot)
    return stream
  }

  private func removeObserver(_ id: UUID) { observers[id] = nil }

  private func publish() {
    guard !observers.isEmpty else { return }
    let current = snapshot
    for continuation in observers.values { continuation.yield(current) }
  }

  // MARK: Loading

  private var query: KubeQuery { KubeQuery(limit: options.limit) }

  /// Lists the objects of `namespaces` (the selected ones by default) and merges them in.
  /// Returns the objects listed, or `nil` when the load failed or was cancelled.
  /// `onLoadFailure` receives a failure of the list instead of making the load fail, as in
  /// the TypeScript store.
  @discardableResult
  public func loadAll(
    namespaces: [String]? = nil, merge: Bool = true, onLoadFailure: (@Sendable (Error) -> Void)? = nil
  ) async -> [T]? {
    let namespaces = namespaces ?? filter.contextNamespaces
    isLoading = true
    publish()
    defer {
      isLoading = false
      publish()
    }

    do {
      let listed = try await loadItems(namespaces: namespaces, onLoadFailure: onLoadFailure)
      mergeItems(listed, merge: merge, namespaces: namespaces)
      isLoaded = true
      failedLoading = false
      return listed
    } catch {
      // A load that was cancelled, for example by a view that went away, is not a failure.
      // Nothing waits on it, and it must not wipe what a newer load put in.
      if isAbortError(error) || Task.isCancelled { return nil }

      reset()
      failedLoading = true
      return nil
    }
  }

  /// Loads unless a load is running, or the store is loaded and `force` is false.
  @discardableResult
  public func reloadAll(force: Bool = false, namespaces: [String]? = nil, merge: Bool = true) async -> [T]? {
    if isLoading || (isLoaded && !force) { return nil }
    return await loadAll(namespaces: namespaces, merge: merge)
  }

  private func loadItems(namespaces: [String], onLoadFailure: (@Sendable (Error) -> Void)?) async throws -> [T] {
    if !resource.isNamespaced || filter.isLoadingAll(namespaces) {
      if resource.isNamespaced { loadedNamespaces = [] }

      do {
        return try await list(namespace: "")
      } catch {
        // An aborted list is not a failure: it propagates to `loadAll`, which ignores it.
        guard let onLoadFailure, !isAbortError(error), !Task.isCancelled else { throw error }

        onLoadFailure(KubeStoreError.failedToLoad(resource.plural, error))
        // Loading all: nothing may stay on display.
        clearItems()
        return []
      }
    }

    loadedNamespaces = namespaces

    let results = await withTaskGroup(of: (Int, Result<[T], Error>).self) { group in
      for (index, namespace) in namespaces.enumerated() {
        group.addTask { (index, await Result { try await self.list(namespace: namespace) }) }
      }

      var collected = [Result<[T], Error>?](repeating: nil, count: namespaces.count)
      for await (index, result) in group { collected[index] = result }
      return collected.compactMap { $0 }
    }

    var listed: [T] = []

    for result in results {
      switch result {
      case .success(let part):
        listed.append(contentsOf: part)
      case .failure(let error):
        if isAbortError(error) || Task.isCancelled { throw error }
        guard let onLoadFailure else { throw error }
        onLoadFailure(KubeStoreError.failedToLoad(resource.plural, error))
      }
    }

    return listed
  }

  private func list(namespace: String) async throws -> [T] {
    let result = try await client.list(T.self, resource: resource, namespace: namespace, query: query)
    if let version = result.resourceVersion { noteResourceVersion(version, namespace: namespace) }
    return result.items
  }

  private func noteResourceVersion(_ version: String, namespace: String) {
    resourceVersions[namespace] = version
    resourceVersions[""] = version
  }

  private func mergeItems(_ listed: [T], merge: Bool, namespaces: [String]) {
    var next = listed

    if merge && resource.isNamespaced {
      let replaced = Set(namespaces)
      var kept = items.filter { !replaced.contains($0.namespace ?? "") }
      kept.append(contentsOf: listed)
      next = kept
    }

    replaceItems(next.stableSorted(by: order))
  }

  private func replaceItems(_ next: [T]) {
    items = next
    indexByUID = Dictionary(minimumCapacity: next.count)
    for (index, item) in next.enumerated() {
      if let uid = item.uid, indexByUID[uid] == nil { indexByUID[uid] = index }
    }
    generation += 1
  }

  private func clearItems() {
    replaceItems([])
  }

  private func reset() {
    clearItems()
    isLoaded = false
    loadedNamespaces = nil
  }

  // MARK: Get and patch

  /// The object from the store, or the one fetched from the cluster, which is then added.
  public func load(name: String, namespace: String? = nil) async throws -> T {
    if let found = item(name: name, namespace: namespace) { return found }

    let fetched = try await client.get(T.self, resource: resource, name: name, namespace: namespace)
    put(fetched)
    return fetched
  }

  /// Patches the object in the cluster and puts the answer in the store.
  public func patch(_ object: T, body: Data, strategy: KubePatchStrategy = .json) async throws -> T {
    let patched = try await client.patch(
      T.self, resource: resource, name: object.name, namespace: object.namespace, body: body, strategy: strategy)
    put(patched)
    return patched
  }

  private func put(_ object: T) {
    if let uid = object.uid, let index = indexByUID[uid] {
      let previous = items[index]
      items[index] = object
      if order(previous, object) || order(object, previous) {
        replaceItems(items.stableSorted(by: order))
      } else {
        generation += 1
      }
    } else {
      var next = items
      next.append(object)
      replaceItems(next.stableSorted(by: order))
    }
    publish()
  }

  // MARK: Watching

  /// Ends every watch of the store and refuses new ones.
  public func stopWatching() {
    isStopped = true
    for task in watchTasks.values { task.cancel() }
    watchTasks.removeAll()
  }

  /// Starts the watches of the loaded namespaces. Call it after `loadAll`: a watch needs
  /// the resource version of a list. Cancel the returned subscription to end them.
  public func subscribe(onLoadFailure: (@Sendable (Error) -> Void)? = nil) -> KubeSubscription {
    guard !isStopped else { return KubeSubscription(task: nil) }

    let id = UUID()
    let task = Task { [weak self] in
      await self?.runSubscription(onLoadFailure: onLoadFailure)
      await self?.removeWatchTask(id)
    }
    watchTasks[id] = task
    return KubeSubscription(task: task)
  }

  private func removeWatchTask(_ id: UUID) { watchTasks[id] = nil }

  private func runSubscription(onLoadFailure: (@Sendable (Error) -> Void)?) async {
    var namespaces = [""]

    if resource.isNamespaced {
      // A store that is not loaded yet has no resource version to watch from.
      while loadedNamespaces == nil {
        do { try await sleep(.milliseconds(100)) } catch { return }
      }

      let loaded = loadedNamespaces ?? []
      namespaces = filter.isGlobalWatchEnabled && loaded.isEmpty ? [""] : loaded
    }

    await withTaskGroup(of: Void.self) { group in
      for namespace in namespaces {
        group.addTask { await self.watchNamespace(namespace, onLoadFailure: onLoadFailure) }
      }
    }
  }

  private func watchNamespace(_ namespace: String, onLoadFailure: (@Sendable (Error) -> Void)?) async {
    guard resourceVersions[namespace] != nil else { return }

    var failures = 0

    while !Task.isCancelled && !isStopped {
      guard isLoaded else {
        // A watch of a store that was reset has nothing to apply its events to.
        do { try await sleep(options.restartDelay) } catch { return }
        continue
      }

      do {
        try await watchOnce(namespace, failures: &failures)
        // The stream ended, as it does at the timeout, or broke after it connected: start
        // again after a pause. This is no failure, as in `KubeApi.watch`.
        try await sleep(options.restartDelay)
      } catch KubeError.watchStalled {
        continue
      } catch {
        if isAbortError(error) || Task.isCancelled { return }

        switch error as? KubeError {
        case .http(let code) where code == 404 || code == 401:
          // The API has gone, or the credentials are not permitted: do not retry.
          return
        case .status(let status) where status.code == 410:
          // The resource version has gone: reload, which gives a new one.
          do { try await sleep(options.reloadDelay) } catch { return }
          if namespace.isEmpty {
            await loadAll(merge: false, onLoadFailure: onLoadFailure)
          } else {
            await loadAll(namespaces: [namespace], onLoadFailure: onLoadFailure)
          }
        default:
          // Any other failure to connect, or another `ERROR` event, including a 401 or 404
          // in one: try again after the wait the reconnect policy decides.
          failures += 1
          do { try await reconnect.wait(failures: failures) } catch { return }
        }
      }
    }
  }

  /// One watch request, up to the end of its stream. The resource version is the latest the
  /// store has seen for the namespace.
  private func watchOnce(_ namespace: String, failures: inout Int) async throws {
    let events = try await client.watch(
      T.self, resource: resource, namespace: namespace, resourceVersion: resourceVersions[namespace],
      timeoutSeconds: options.watchTimeoutSeconds)

    failures = 0
    await reconnect.connected()

    // The server closes the stream at the timeout. A stream still open well after it is
    // stuck, as on a network that dropped without telling, and starts again.
    let stall = Duration.seconds(Double(options.watchTimeoutSeconds) * 1.1)
    let sleep = sleep

    try await withThrowingTaskGroup(of: Void.self) { group in
      group.addTask {
        do {
          for try await event in events { await self.receive(event, namespace: namespace) }
        } catch let error as KubeError {
          // An `ERROR` event: the caller decides.
          throw error
        } catch {
          // The connection broke after it was accepted: the same as the end of the stream.
          if isAbortError(error) { throw error }
        }
      }
      group.addTask {
        try await sleep(stall)
        throw KubeError.watchStalled
      }

      defer { group.cancelAll() }
      try await group.next()
    }
  }

  // MARK: Events

  private func receive(_ event: WatchEvent<T>, namespace: String) {
    guard isLoaded else { return }

    let version: String?
    switch event {
    case .added(let object), .modified(let object), .deleted(let object): version = object.resourceVersion
    case .bookmark(let bookmarked): version = bookmarked
    }
    if let version { noteResourceVersion(version, namespace: namespace) }

    pending.append((namespace, event))
    scheduleFlush()
  }

  private func scheduleFlush() {
    guard flushTask == nil else { return }

    if options.flushDelay <= .zero {
      flush()
      return
    }

    let delay = options.flushDelay
    let sleep = sleep
    flushTask = Task { [weak self] in
      try? await sleep(delay)
      await self?.flush()
    }
  }

  /// Applies the collected events with one pass over the store: one index for the pass, a
  /// hole for each deleted object so that the indices stay valid, and a sort only when an
  /// object was added or its sort key changed.
  func flush() {
    flushTask = nil
    let events = pending
    pending.removeAll(keepingCapacity: true)
    guard !events.isEmpty else { return }

    var working: [T?] = items
    var index = indexByUID
    var changed = false
    var needsSort = false

    for (_, event) in events {
      switch event {
      case .bookmark: continue

      case .added(let object), .modified(let object):
        guard let uid = object.uid else { continue }

        if let position = index[uid], let existing = working[position] {
          // Resource versions are opaque: equal means a replay of what the store has.
          if let version = object.resourceVersion, existing.resourceVersion == version { continue }
          needsSort = needsSort || order(existing, object) || order(object, existing)
          working[position] = object
        } else {
          index[uid] = working.count
          working.append(object)
          needsSort = true
        }
        changed = true

      case .deleted(let object):
        guard let uid = object.uid, let position = index[uid] else { continue }
        working[position] = nil
        index[uid] = nil
        changed = true
      }
    }

    guard changed else { return }

    var next = working.compactMap { $0 }
    if needsSort { next = next.stableSorted(by: order) }
    replaceItems(next)
    publish()
  }
}

/// A failure of the list, with the resource it was for.
public enum KubeStoreError: Error, Sendable {
  case failedToLoad(String, Error)
}
