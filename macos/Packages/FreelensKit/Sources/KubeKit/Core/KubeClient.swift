/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation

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

/// List, get, patch and watch of Kubernetes objects of one cluster. It mirrors
/// `KubeApi` of `packages/kube-api`.
public struct KubeClient: Sendable {
  /// The number of items `list` asks for per request when the caller gives no `limit`.
  public static let listPageSize = 500
  /// The prefix of the Kubernetes API on the proxy.
  public static let apiBase = "/api-kube"

  private let transport: any KubeTransport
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

  // MARK: Get and patch

  public func get<T: KubeObject>(
    _ type: T.Type, resource: KubeResource, name: String, namespace: String? = nil
  ) async throws -> T {
    let objectPath = resource.objectPath(name: name, namespace: namespace)
    let response = try await transport.send(KubeRequest(path: path(objectPath, KubeQuery())))
    return try decodeObject(T.self, resource, "GET \(objectPath)", try checked(response))
  }

  public func patch<T: KubeObject>(
    _ type: T.Type, resource: KubeResource, name: String, namespace: String? = nil, body: Data,
    strategy: KubePatchStrategy = .json
  ) async throws -> T {
    let objectPath = resource.objectPath(name: name, namespace: namespace)
    let request = KubeRequest(
      method: "PATCH", path: path(objectPath, KubeQuery()), headers: ["Content-Type": strategy.contentType],
      body: body)
    let response = try await transport.send(request)
    return try decodeObject(T.self, resource, "PATCH \(objectPath)", try checked(response))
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

/// The 410 of a `continue` token that has expired, told apart from a 410 of the first page.
private struct ExpiredContinue: Error {
  let gone: KubeStatus
}
