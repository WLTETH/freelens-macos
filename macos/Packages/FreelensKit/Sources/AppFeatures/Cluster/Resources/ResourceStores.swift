/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation
import KubeKit
import Observation

/// What the registry needs of a store, whatever its kind.
protocol RegisteredResourceStore: AnyObject, Sendable {
  func setFilter(_ filter: NamespaceFilter) async
  func stopWatching() async
}

extension KubeObjectStore: RegisteredResourceStore {}

/// The stores of one cluster, one per kind, made when a page first asks for one. It is the store
/// registry of the Electron app (`apiManager.getStore`) together with `subscribeStores` of
/// `KubeWatchApi`.
///
/// - `store(of:)` gives the store of a kind. Every page that asks for the same kind gets the same
///   store, so a kind loads once however many pages show it.
/// - `watch(_:)` loads a store and keeps it current while the returned watch lives. The watches of
///   a store share one load and one watch of the cluster, which ends with the last of them. A
///   namespaced store follows the selected namespaces.
/// - `stop()` ends every watch, when the session ends.
@MainActor
public final class ResourceStoreRegistry {
  private struct Key: Hashable {
    let type: ObjectIdentifier
    let resource: KubeResource
  }

  private let client: KubeClient
  private let selection: NamespaceSelection
  private let reconnect: any WatchReconnect
  /// Runs before a namespaced store loads: the namespaces of the cluster have to be known to tell
  /// whether all of them are selected.
  var prepare: @MainActor () async -> Void
  private var stores: [Key: any RegisteredResourceStore] = [:]
  private var watches: [ObjectIdentifier: SharedResourceWatch] = [:]
  /// The resource of each store, which the actor does not hand out without a hop.
  private var resourceOfStore: [ObjectIdentifier: KubeResource] = [:]
  private var isStopped = false

  init(
    client: KubeClient, selection: NamespaceSelection, reconnect: any WatchReconnect = BackoffWatchReconnect(),
    prepare: @escaping @MainActor () async -> Void = {}
  ) {
    self.client = client
    self.selection = selection
    self.reconnect = reconnect
    self.prepare = prepare
  }

  /// The store of a kind. The options and the order apply when the store is made; a later call
  /// gets the store as it was made.
  public func store<T: KubeObject>(
    of type: T.Type = T.self, resource: KubeResource, options: KubeObjectStore<T>.Options = .init(),
    order: (@Sendable (T, T) -> Bool)? = nil
  ) -> KubeObjectStore<T> {
    let key = Key(type: ObjectIdentifier(type), resource: resource)
    if let store = stores[key] as? KubeObjectStore<T> { return store }
    let store = KubeObjectStore<T>(
      client: client, resource: resource, filter: resource.isNamespaced ? selection.filter : NamespaceFilter(),
      options: options, reconnect: reconnect, order: order ?? { defaultKubeOrder($0, $1) })
    stores[key] = store
    resourceOfStore[ObjectIdentifier(store)] = resource
    if isStopped { Task { await store.stopWatching() } }
    return store
  }

  /// The store of a kind with the resource of its model.
  public func store<T: KubeModel>(
    of type: T.Type = T.self, options: KubeObjectStore<T>.Options = .init(), order: (@Sendable (T, T) -> Bool)? = nil
  ) -> KubeObjectStore<T> {
    store(of: type, resource: T.resource, options: options, order: order)
  }

  /// Makes a store that the session made itself the store of its kind.
  func register<T: KubeModel>(_ store: KubeObjectStore<T>, resource: KubeResource = T.resource) {
    stores[Key(type: ObjectIdentifier(T.self), resource: resource)] = store
    resourceOfStore[ObjectIdentifier(store)] = resource
  }

  /// The resources of the stores made so far.
  public var resources: [KubeResource] { stores.keys.map(\.resource) }

  /// Loads the store and keeps it current until `cancel` is called on the returned watch. The store
  /// has to come from this registry.
  public func watch<T: KubeObject>(_ store: KubeObjectStore<T>) -> ResourceWatch {
    let id = ObjectIdentifier(store)
    let shared: SharedResourceWatch
    if let existing = watches[id] {
      shared = existing
    } else {
      guard let resource = resourceOfStore[id] else {
        preconditionFailure("The store is not one of the registry")
      }
      shared = SharedResourceWatch(
        resource: resource,        store: store, selection: selection, prepare: { [weak self] in await self?.prepare() })
      watches[id] = shared
      if !isStopped { shared.start() }
    }
    shared.count += 1
    return ResourceWatch(shared: shared) { [weak self] in
      shared.count -= 1
      guard shared.count == 0 else { return }
      shared.stop()
      if self?.watches[id] === shared { self?.watches[id] = nil }
    }
  }

  /// Sets the selected namespaces on every namespaced store.
  func setFilter(_ filter: NamespaceFilter) async {
    for (key, store) in stores where key.resource.isNamespaced {
      await store.setFilter(filter)
    }
  }

  /// Ends every watch, and refuses new ones.
  func stop() {
    isStopped = true
    for watch in watches.values { watch.stop() }
    watches.removeAll()
    let stores = Array(stores.values)
    Task {
      for store in stores { await store.stopWatching() }
    }
  }
}

/// One watch of a store, from `ResourceStoreRegistry.watch`. Cancel it when the view that needs the
/// store goes away.
@MainActor
public final class ResourceWatch {
  private let shared: SharedResourceWatch
  private var release: (() -> Void)?

  init(shared: SharedResourceWatch, release: @escaping () -> Void) {
    self.shared = shared
    self.release = release
  }

  /// Why the last loads failed, one text per failure, as the warning icon of a list shows them.
  /// They clear when the selected namespaces change.
  public var loadErrors: [String] { shared.loadErrors }

  public func cancel() {
    release?()
    release = nil
  }
}

/// The load and the watch of one store that all its `ResourceWatch`es share (`watchStore` of
/// `KubeWatchApi`). A namespaced store loads the selected namespaces, and loads again when they
/// change, except while all of them stay selected.
@MainActor
@Observable
final class SharedResourceWatch {
  var count = 0
  private(set) var loadErrors: [String] = []

  @ObservationIgnored private let selection: NamespaceSelection
  @ObservationIgnored private let prepare: @MainActor () async -> Void
  @ObservationIgnored private let isNamespaced: Bool
  @ObservationIgnored private let apiBase: String
  @ObservationIgnored private let load: @MainActor ([String], @escaping @Sendable (Error) -> Void) async -> Void
  @ObservationIgnored private let subscribe: @MainActor (@escaping @Sendable (Error) -> Void) async -> KubeSubscription
  @ObservationIgnored private var task: Task<Void, Never>?
  @ObservationIgnored private var loading: Task<Void, Never>?
  @ObservationIgnored private var subscription: KubeSubscription?
  /// Names the load whose errors count.
  @ObservationIgnored private var currentLoad: UUID?

  convenience init<T: KubeObject>(
    resource: KubeResource, store: KubeObjectStore<T>, selection: NamespaceSelection,
    prepare: @escaping @MainActor () async -> Void
  ) {
    self.init(
      resource: resource, selection: selection, prepare: prepare,
      load: { namespaces, failed in
        await store.setFilter(selection.filter)
        await store.loadAll(namespaces: namespaces, onLoadFailure: failed)
      },
      subscribe: { failed in await store.subscribe(onLoadFailure: failed) })
  }

  /// A watch whose load and subscription are given, for tests of how it handles their failures.
  init(
    resource: KubeResource, selection: NamespaceSelection, prepare: @escaping @MainActor () async -> Void,
    load: @escaping @MainActor ([String], @escaping @Sendable (Error) -> Void) async -> Void,
    subscribe: @escaping @MainActor (@escaping @Sendable (Error) -> Void) async -> KubeSubscription
  ) {
    self.selection = selection
    self.prepare = prepare
    isNamespaced = resource.isNamespaced
    apiBase = ResourceLink.apiBase(of: resource)
    self.load = load
    self.subscribe = subscribe
  }

  func start() {
    guard task == nil else { return }
    task = Task { [weak self] in
      guard let self else { return }
      guard self.isNamespaced else {
        self.reload(namespaces: [])
        return
      }
      await self.prepare()
      guard !Task.isCancelled else { return }
      var last: (namespaces: [String], selectedAll: Bool)?
      for await next in Observations({ [selection] in
        (namespaces: selection.contextNamespaces, selectedAll: selection.filter.hasSelectedAll)
      }) {
        if let previous = last {
          if previous.namespaces == next.namespaces && previous.selectedAll == next.selectedAll { continue }
          // A namespace was added or removed while all are selected: the watch of all of them sees it.
          if previous.selectedAll && next.selectedAll {
            last = next
            continue
          }
          self.loadErrors = []
        }
        last = next
        self.reload(namespaces: next.namespaces)
      }
    }
  }

  /// Ends the load and the watch of the namespaces before, and starts those of `namespaces`.
  func reload(namespaces: [String]) {
    loading?.cancel()
    subscription?.cancel()
    subscription = nil
    let apiBase = apiBase
    // An error counts only while the load that raised it is the current one: a load that a namespace
    // change cancelled can still fail after the change cleared the errors.
    let token = UUID()
    currentLoad = token
    let failed: @Sendable (Error) -> Void = { [weak self] error in
      let message = ResourceErrors.message(error, apiBase: apiBase)
      Task { @MainActor in
        guard let self, self.currentLoad == token else { return }
        self.loadErrors.append(message)
      }
    }
    loading = Task { [weak self, load, subscribe] in
      await load(namespaces, failed)
      // A load that was cancelled was replaced by a newer one, or the watch ended: it starts no watch.
      guard !Task.isCancelled else { return }
      let subscription = await subscribe(failed)
      guard !Task.isCancelled, let self else {
        subscription.cancel()
        return
      }
      self.subscription = subscription
    }
  }

  func stop() {
    task?.cancel()
    task = nil
    loading?.cancel()
    loading = nil
    currentLoad = nil
    subscription?.cancel()
    subscription = nil
  }
}

/// The texts of the failures of a store, as `getLoadErrorMessage` of the list layout writes them: the
/// message, then the message of its cause.
public enum ResourceErrors {
  /// - Parameter apiBase: The path of the list of the store, which a failed load names.
  public static func message(_ error: Error, apiBase: String? = nil) -> String {
    switch error {
    case KubeStoreError.failedToLoad(let plural, let cause):
      return "Failed to load \(apiBase ?? plural): \(message(cause))"
    case KubeError.status(let status):
      return status.message.isEmpty ? status.explanation : status.message
    case KubeError.http(let code):
      return "HTTP \(code)"
    case KubeError.invalidResponse(let text):
      return text
    case let error as LocalizedError:
      return error.errorDescription ?? String(describing: error)
    default:
      return String(describing: error)
    }
  }
}

extension ResourceLink {
  /// `apiBase` of the TypeScript `KubeApi`: the path of the list of all objects of the kind.
  static func apiBase(of resource: KubeResource) -> String {
    "\(resource.apiPrefix)/\(apiVersion(of: resource))/\(resource.plural)"
  }
}
