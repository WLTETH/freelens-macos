/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation
import Synchronization

/// The objects of a list and the resource version of the list.
public struct KubeList<T: KubeObject>: Sendable {
  public var items: [T]
  public var resourceVersion: String?
}

public enum KubePatchStrategy: String, Sendable {
  case json
  case merge
  case strategic

  var contentType: String {
    switch self {
    case .json: "application/json-patch+json"
    case .merge: "application/merge-patch+json"
    case .strategic: "application/strategic-merge-patch+json"
    }
  }
}

/// List, get, create, update, patch, delete, scale and watch of Kubernetes objects of one cluster. It mirrors
/// `KubeApi` of `packages/kube-api`.
public struct KubeClient: Sendable {
  /// The number of items `list` asks for per request when the caller gives no `limit`.
  public static let listPageSize = 500
  /// The prefix of the Kubernetes API on the proxy.
  public static let apiBase = "/api-kube"

  private let transport: any KubeTransport
  /// The versions found for the resources of this cluster, shared by the copies of the client.
  private let versions = ResolvedVersions()
  private let sleep: @Sendable (Duration) async throws -> Void

  public init(
    transport: any KubeTransport,
    sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
  ) {
    self.transport = transport
    self.sleep = sleep
  }

  private func path(_ path: String, _ query: KubeQuery) -> String {
    let queryString = query.queryString
    return Self.apiBase + path + (queryString.isEmpty ? "" : "?\(queryString)")
  }

  private func checked(_ response: KubeResponse) throws -> Data {
    guard (200..<300).contains(response.status) else {
      throw Self.failure(status: response.status, body: response.body)
    }
    return response.body
  }

  static func failure(status: Int, body: Data) -> KubeError {
    if let parsed = try? JSONDecoder().decode(KubeStatus.self, from: body), parsed.code != 0 {
      return .status(parsed)
    }
    return .http(status)
  }

  // MARK: List

  private struct ListResponse<T: KubeObject>: Decodable {
    struct Metadata: Decodable {
      var resourceVersion: String?
      var `continue`: String?
    }

    var apiVersion: String?
    var metadata: Metadata?
    var items: [T]

    /// An item without `metadata` is skipped, as the TypeScript does, instead of failing the list.
    private struct Item: Decodable {
      var value: T?

      private enum CodingKeys: String, CodingKey { case metadata }

      init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        guard container.contains(.metadata), !(try container.decodeNil(forKey: .metadata)) else { return }
        value = try T(from: decoder)
      }
    }

    private enum CodingKeys: String, CodingKey { case apiVersion, metadata, items }

    init(from decoder: Decoder) throws {
      let container = try decoder.container(keyedBy: CodingKeys.self)
      apiVersion = try container.decodeIfPresent(String.self, forKey: .apiVersion)
      metadata = try container.decodeIfPresent(Metadata.self, forKey: .metadata)
      // The API server answers an empty page with `items: null`.
      items = (try container.decodeIfPresent([Item].self, forKey: .items) ?? []).compactMap(\.value)
    }
  }

  /// Lists the objects of `resource`, in `namespace` or, when it is empty, in all of them.
  ///
  /// Without a `limit` or `continue` in `query` the list is requested in pages of
  /// `listPageSize`, following the `continue` token of each page. A `continue` token that
  /// has expired (410) starts the list again from the first page, once. With a `limit` or
  /// `continue` of the caller it makes one request and returns that page.
  public func list<T: KubeObject>(
    _ type: T.Type, resource: KubeResource, namespace: String = "", query: KubeQuery = KubeQuery()
  ) async throws -> KubeList<T> {
    let resource = try await resolved(type, resource)
    let listPath = resource.collectionPath(namespace: namespace)

    if query.limit != nil || query.continue != nil {
      let page: ListResponse<T> = try await decodePage(resource, listPath, query)
      return KubeList(items: page.items, resourceVersion: page.metadata?.resourceVersion)
    }

    do {
      return try await listAllPages(type, resource, listPath, query)
    } catch is ExpiredContinue {
      do {
        return try await listAllPages(type, resource, listPath, query)
      } catch let error as ExpiredContinue {
        throw KubeError.status(error.gone)
      }
    }
  }

  private func decodePage<T: KubeObject>(_ resource: KubeResource, _ listPath: String, _ query: KubeQuery) async throws -> ListResponse<T> {
    let response = try await transport.send(KubeRequest(path: path(listPath, query)))
    do {
      var page = try JSONDecoder().decode(ListResponse<T>.self, from: try checked(response))
      // As `parseResponse`: the kind of the resource and the version of the list on each
      // item, which the API server leaves out, and a self link.
      let apiVersion = page.apiVersion ?? resource.apiVersionWithGroup
      page.items = page.items.map {
        $0.completing(
          kind: resource.kind, apiVersion: apiVersion,
          selfLink: resource.selfLink(name: $0.name, namespace: $0.namespace))
      }
      return page
    } catch let error as DecodingError {
      throw KubeError.invalidResponse("GET \(listPath): \(error)")
    }
  }

  private func listAllPages<T: KubeObject>(
    _ type: T.Type, _ resource: KubeResource, _ listPath: String, _ query: KubeQuery) async throws
    -> KubeList<T>
  {
    var first = query
    first.limit = Self.listPageSize
    var page: ListResponse<T> = try await decodePage(resource, listPath, first)
    var items = page.items

    while let token = page.metadata?.continue, !token.isEmpty {
      try Task.checkCancellation()

      // The API server rejects a resourceVersion together with continue.
      var next = query
      next.resourceVersion = nil
      next.limit = Self.listPageSize
      next.continue = token

      do {
        page = try await decodePage(resource, listPath, next)
      } catch KubeError.status(let status) where status.code == 410 {
        throw ExpiredContinue(gone: status)
      }

      items.append(contentsOf: page.items)
    }

    return KubeList(items: items, resourceVersion: page.metadata?.resourceVersion)
  }

  // MARK: Reachability

  /// Whether the cluster answers, as the probe of `watchReconnectInjectable` asks it: `GET /version`
  /// through the proxy, which answers 500 itself when it cannot reach the cluster. Any other answer
  /// of the API server, a 403 included, means it is up. A failed request, or no answer within
  /// `timeout`, counts as none.
  public func isReachable(timeout: Duration = .seconds(5)) async -> Bool {
    let transport = transport
    return await withTaskGroup(of: Bool.self) { group in
      group.addTask {
        guard let response = try? await transport.send(KubeRequest(path: Self.apiBase + "/version")) else {
          return false
        }
        return response.status < 500
      }
      group.addTask {
        try? await Task.sleep(for: timeout)
        return false
      }
      let answered = await group.next() ?? false
      group.cancelAll()
      return answered
    }
  }

  // MARK: Get and patch

  public func get<T: KubeObject>(
    _ type: T.Type, resource: KubeResource, name: String, namespace: String? = nil
  ) async throws -> T {
    let resource = try await resolved(type, resource)
    let objectPath = resource.objectPath(name: name, namespace: namespace)
    let response = try await transport.send(KubeRequest(path: path(objectPath, KubeQuery())))
    return try decodeObject(T.self, resource, "GET \(objectPath)", try checked(response))
  }

  public func patch<T: KubeObject>(
    _ type: T.Type, resource: KubeResource, name: String, namespace: String? = nil, body: Data,
    strategy: KubePatchStrategy = .json
  ) async throws -> T {
    let resource = try await resolved(type, resource)
    let objectPath = resource.objectPath(name: name, namespace: namespace)
    let request = KubeRequest(
      method: "PATCH", path: path(objectPath, KubeQuery()), headers: ["Content-Type": strategy.contentType],
      body: body)
    let response = try await transport.send(request)
    return try decodeObject(T.self, resource, "PATCH \(objectPath)", try checked(response))
  }

  // MARK: Other requests

  /// Sends a request the verbs here do not cover and returns the body of a 2xx answer. A failed answer
  /// throws as the verbs do. `request.path` goes to the proxy as given: for the Kubernetes API prefix it
  /// with `apiBase`, as in `/api-kube/api/v1/namespaces/web/pods/web-1/eviction`.
  public func send(_ request: KubeRequest) async throws -> Data {
    try checked(try await transport.send(request))
  }

  // MARK: Create, update, delete and scale

  /// Creates an object, as `KubeApi.create`: posts `body`, a JSON object, with `kind`,
  /// `apiVersion` and, when given, `metadata.name` and `metadata.namespace` set over it.
  /// A namespaced kind without a `namespace` posts to `default`.
  public func create<T: KubeObject>(
    _ type: T.Type, resource: KubeResource, name: String? = nil, namespace: String? = nil, body: Data
  ) async throws -> T {
    let resource = try await resolved(type, resource)
    let createPath = resource.createPath(namespace: namespace)
    var overrides: [String: Any] = ["kind": resource.kind, "apiVersion": resource.apiVersionWithGroup]
    var metadata: [String: Any] = [:]
    if let name { metadata["name"] = name }
    if let namespace { metadata["namespace"] = namespace }
    if !metadata.isEmpty { overrides["metadata"] = metadata }

    let request = KubeRequest(
      method: "POST", path: path(createPath, KubeQuery()), headers: Self.jsonHeaders,
      body: try Self.merged(body, with: overrides, "POST \(createPath)"))
    let response = try await transport.send(request)
    return try decodeObject(T.self, resource, "POST \(createPath)", try checked(response))
  }

  /// Replaces an object, as `KubeApi.update`: puts `body`, a JSON object, with
  /// `metadata.name` and `metadata.namespace` set over it.
  public func update<T: KubeObject>(
    _ type: T.Type, resource: KubeResource, name: String, namespace: String? = nil, body: Data
  ) async throws -> T {
    let resource = try await resolved(type, resource)
    let objectPath = resource.objectPath(name: name, namespace: namespace)
    var metadata: [String: Any] = ["name": name]
    if let namespace { metadata["namespace"] = namespace }

    let request = KubeRequest(
      method: "PUT", path: path(objectPath, KubeQuery()), headers: Self.jsonHeaders,
      body: try Self.merged(body, with: ["metadata": metadata], "PUT \(objectPath)"))
    let response = try await transport.send(request)
    return try decodeObject(T.self, resource, "PUT \(objectPath)", try checked(response))
  }

  /// Deletes an object, as `KubeApi.delete`. The query always carries `propagationPolicy`; the
  /// body is a `DeleteOptions` only when `deleteOptions` is given, and its own
  /// `propagationPolicy` stays in the body. Returns the body of the answer, a `Status` or the object.
  @discardableResult
  public func delete<T: KubeObject>(
    _ type: T.Type, resource: KubeResource, name: String, namespace: String? = nil,
    propagationPolicy: KubePropagationPolicy = .background, deleteOptions: KubeDeleteOptions? = nil
  ) async throws -> Data {
    let resource = try await resolved(type, resource)
    let objectPath = resource.objectPath(name: name, namespace: namespace)
    let query = KubeQuery(propagationPolicy: propagationPolicy.rawValue)
    let request = KubeRequest(
      method: "DELETE", path: path(objectPath, query), headers: Self.jsonHeaders,
      body: try deleteOptions.map { try JSONEncoder().encode($0) })
    return try checked(try await transport.send(request))
  }

  /// The `/scale` sub-resource, as `getResourceScale`.
  public func getScale<T: KubeObject>(
    _ type: T.Type, resource: KubeResource, name: String, namespace: String? = nil
  ) async throws -> KubeScale {
    let resource = try await resolved(type, resource)
    let scalePath = resource.objectPath(name: name, namespace: namespace) + "/scale"
    let response = try await transport.send(KubeRequest(path: path(scalePath, KubeQuery())))
    do {
      return try JSONDecoder().decode(KubeScale.self, from: try checked(response))
    } catch let error as DecodingError {
      throw KubeError.invalidResponse("GET \(scalePath): \(error)")
    }
  }

  /// `getReplicas` of the workload APIs: `status.replicas` of the scale.
  public func replicas<T: KubeObject>(
    _ type: T.Type, resource: KubeResource, name: String, namespace: String? = nil
  ) async throws -> Int {
    try await getScale(type, resource: resource, name: name, namespace: namespace).status?.replicas ?? 0
  }

  /// `scaleResource`: a merge patch of `spec.replicas` on the `/scale` sub-resource.
  @discardableResult
  public func scale<T: KubeObject>(
    _ type: T.Type, resource: KubeResource, name: String, namespace: String? = nil, replicas: Int
  ) async throws -> KubeScale {
    let resource = try await resolved(type, resource)
    let scalePath = resource.objectPath(name: name, namespace: namespace) + "/scale"
    let body = try JSONEncoder().encode(["spec": ["replicas": replicas]])
    let request = KubeRequest(
      method: "PATCH", path: path(scalePath, KubeQuery()),
      headers: ["Content-Type": KubePatchStrategy.merge.contentType], body: body)
    let response = try await transport.send(request)
    do {
      return try JSONDecoder().decode(KubeScale.self, from: try checked(response))
    } catch let error as DecodingError {
      throw KubeError.invalidResponse("PATCH \(scalePath): \(error)")
    }
  }

  private static let jsonHeaders = ["Content-Type": "application/json"]

  /// `body` with `overrides` merged over it, as lodash `merge` does: objects merge key by key.
  private static func merged(_ body: Data, with overrides: [String: Any], _ what: String) throws -> Data {
    guard var object = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any] else {
      throw KubeError.invalidResponse("\(what): the body is not a JSON object")
    }
    for (key, value) in overrides {
      if let source = value as? [String: Any], var target = object[key] as? [String: Any] {
        target.merge(source) { _, new in new }
        object[key] = target
      } else {
        object[key] = value
      }
    }
    return try JSONSerialization.data(withJSONObject: object)
  }

  private func decodeObject<T: KubeObject>(_ type: T.Type, _ resource: KubeResource, _ what: String, _ data: Data)
    throws -> T
  {
    do {
      let object = try JSONDecoder().decode(T.self, from: data)
      return object.completing(
        kind: nil, apiVersion: nil, selfLink: resource.selfLink(name: object.name, namespace: object.namespace))
    } catch {
      throw KubeError.invalidResponse("\(what): \(error)")
    }
  }

  // MARK: Watch

  /// One watch request. The stream ends when the server closes it, and throws when the
  /// request fails (`KubeError.http` for an HTTP error, any other error for a lost
  /// connection) or the server sends an `ERROR` event (`KubeError.status`). Cancelling the consumer closes the request.
  public func watch<T: KubeObject>(
    _ type: T.Type, resource: KubeResource, namespace: String = "", resourceVersion: String?,
    timeoutSeconds: Int? = 600
  ) async throws -> AsyncThrowingStream<WatchEvent<T>, Error> {
    let resource = try await resolved(type, resource)
    let query = KubeQuery(resourceVersion: resourceVersion, timeoutSeconds: timeoutSeconds, watch: true)
    let response = try await transport.stream(KubeRequest(path: path(resource.collectionPath(namespace: namespace), query)))

    // The status of the response alone, as the TypeScript watch hands the store the failed
    // `Response`: the store tells it from the `Status` of an `ERROR` event.
    guard (200..<300).contains(response.status) else { throw KubeError.http(response.status) }

    let (events, continuation) = AsyncThrowingStream<WatchEvent<T>, Error>.makeStream()
    let task = Task {
      let decoder = JSONDecoder()
      do {
        for try await line in response.lines {
          if let event = try WatchEvent<T>.parse(line: line, decoder: decoder) {
            // As `modifyWatchEvent`: the self link the object needs.
            continuation.yield(
              event.mapObject {
                $0.completing(
                  kind: nil, apiVersion: nil, selfLink: resource.selfLink(name: $0.name, namespace: $0.namespace))
              })
          }
        }
        continuation.finish()
      } catch {
        continuation.finish(throwing: error)
      }
    }
    continuation.onTermination = { _ in task.cancel() }

    return events
  }
}

// MARK: Version resolution

/// The answer to a version discovery: which versions a group has.
private struct VersionList: Decodable {
  struct Version: Decodable, Equatable {
    var groupVersion: String
    var version: String
  }

  var preferredVersion: Version
  var versions: [Version]
}

private struct ResourceList: Decodable {
  struct Resource: Decodable { var name: String }
  var resources: [Resource]
}

/// The resources found by `checkPreferredVersion`, per declared resource. As `KubeApi` keeps
/// `apiVersionPreferred`, a found version stays for the life of the client.
private final class ResolvedVersions: Sendable {
  private let found = Mutex<[KubeResource: KubeResource]>([:])

  subscript(resource: KubeResource) -> KubeResource? {
    get { found.withLock { $0[resource] } }
    set { found.withLock { $0[resource] = newValue } }
  }
}

extension KubeClient {
  /// The resource of `T` with the version the cluster serves: `checkPreferredVersion` of
  /// `KubeApi`. A kind that does not check uses `resource` as it is.
  fileprivate func resolved<T: KubeObject>(_ type: T.Type, _ resource: KubeResource) async throws -> KubeResource {
    let options = T.versionOptions
    if !options.checkPreferredVersion {
      guard options.fallbackApiBases.isEmpty, options.allowedUsableVersions.isEmpty else {
        throw KubeError.invalidResponse(
          "checkPreferredVersion must be enabled if either fallbackApiBases or allowedUsableVersions are set in KubeApi")
      }
      return resource
    }
    if let known = versions[resource] { return known }

    let found = try await latestApiPrefixGroup(resource, options)
    versions[resource] = found
    return found
  }

  /// `getLatestApiPrefixGroup`: the first of the resource's own base and the fallback bases, in
  /// order, that has the resource, with the first version of its group (the preferred one, then
  /// the others, limited to the allowed ones) that lists it.
  private func latestApiPrefixGroup(_ resource: KubeResource, _ options: KubeVersionOptions) async throws -> KubeResource {
    var bases: [String] = []
    for base in [resource.apiBase] + options.fallbackApiBases where !bases.contains(base) { bases.append(base) }

    for base in bases {
      guard let parsed = Self.parseApiBase(base) else { continue }

      do {
        let list: VersionList = try await discover("\(parsed.apiPrefix)/\(parsed.group)")
        let allowed = options.allowedUsableVersions[parsed.group]
        let ordered = ([list.preferredVersion] + list.versions.filter { $0 != list.preferredVersion })
          .filter { allowed?.contains($0.version) ?? true }

        for version in ordered {
          let found: ResourceList = try await discover("\(parsed.apiPrefix)/\(version.groupVersion)")
          if found.resources.contains(where: { $0.name == parsed.resource }) {
            return KubeResource(
              group: parsed.group, version: version.version, plural: resource.plural, kind: resource.kind,
              isNamespaced: resource.isNamespaced)
          }
        }
      } catch where isAbortError(error) {
        throw error
      } catch {
        // As the TypeScript: try the next base.
      }
    }

    throw KubeError.invalidResponse("Can't find working API for the Kubernetes resource \(resource.plural)")
  }

  private func discover<D: Decodable>(_ discoveryPath: String) async throws -> D {
    let response = try await transport.send(KubeRequest(path: Self.apiBase + discoveryPath))
    return try JSONDecoder().decode(D.self, from: try checked(response))
  }

  /// `parseKubeApi` for what the versions need: the prefix, group and resource of a path such as
  /// `/apis/extensions/v1beta1/ingresses`. A query is ignored.
  static func parseApiBase(_ base: String) -> (apiPrefix: String, group: String, resource: String)? {
    let pathOnly = base.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false)[0]
    guard pathOnly.hasPrefix("/") else { return nil }
    var parts = pathOnly.dropFirst().split(separator: "/", omittingEmptySubsequences: false).map(String.init)
    guard !parts.contains(where: \.isEmpty) else { return nil }

    let prefix = parts.removeFirst()
    var group = ""
    if prefix == "apis" {
      guard parts.count >= 2 else { return nil }
      group = parts.removeFirst()
    } else if prefix != "api" {
      return nil
    }
    guard !parts.isEmpty else { return nil }
    parts.removeFirst()  // the version

    // `namespaces/<namespace>/` in front of the resource, as the TypeScript patterns have it.
    if parts.count >= 3, parts[0] == "namespaces" { parts.removeFirst(2) }
    guard parts.count == 1 || parts.count == 2 else { return nil }
    return ("/" + prefix, group, parts[0])
  }
}

/// The 410 of a `continue` token that has expired, told apart from a 410 of the first page.
private struct ExpiredContinue: Error {
  let gone: KubeStatus
}
