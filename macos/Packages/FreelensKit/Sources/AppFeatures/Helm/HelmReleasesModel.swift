/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import DesignSystem
import Foundation
import KubeKit
import Observation

/// The releases of the selected namespaces (`releasesInjectable`). They load when the page opens and
/// when the namespaces change, and again when a Secret or a ConfigMap that Helm keeps a release in
/// changes, or when an action of the page changes a release. The rows stay while a load runs.
@MainActor
@Observable
public final class HelmReleasesModel {
  public let clusterId: String
  public private(set) var releases: [HelmRelease] = []
  public private(set) var hasLoaded = false
  /// Why the last list failed, or `nil`. The rows of the list before it stay.
  public private(set) var failures: [String] = []

  @ObservationIgnored private let api: any HelmAPI
  @ObservationIgnored private var generation = 0

  public init(clusterId: String, api: any HelmAPI) {
    self.clusterId = clusterId
    self.api = api
  }

  public var state: ListLoadState { hasLoaded ? .loaded : .loading }

  public func release(namespace: String?, name: String?) -> HelmRelease? {
    guard let namespace, let name else { return nil }
    return releases.first { $0.namespace == namespace && $0.name == name }
  }

  /// Lists the releases of the namespaces the filter shows: one request when it shows all of them,
  /// else one per namespace. A later call makes the answer of an earlier one that is still on its
  /// way void.
  public func reload(filter: NamespaceFilter) async {
    generation += 1
    let mine = generation
    let api = api
    let clusterId = clusterId
    var failures: [String] = []
    var lists: [[HelmRelease]] = []
    if filter.hasSelectedAll {
      await collect(&lists, &failures) { try await api.releases(clusterId: clusterId, namespace: nil) }
    } else {
      for namespace in filter.contextNamespaces {
        await collect(&lists, &failures) { try await api.releases(clusterId: clusterId, namespace: namespace) }
      }
    }
    guard mine == generation, !Task.isCancelled else { return }
    // A list that failed everywhere leaves the rows of the list before it, as the doc of `failures` says.
    if !lists.isEmpty || failures.isEmpty {
      releases = lists.flatMap { $0 }
    }
    self.failures = failures
    hasLoaded = true
  }

  private func collect(
    _ lists: inout [[HelmRelease]], _ failures: inout [String], _ request: () async throws -> [HelmRelease]
  ) async {
    do {
      lists.append(try await request())
    } catch is CancellationError {
      return
    } catch {
      failures.append(HelmChartsModel.describe(error))
    }
  }

  /// Reloads the releases now and each time the Helm objects of the cluster change, until the task
  /// ends. `fingerprint` reads what the objects look like; the Electron app watches them instead.
  public func run(
    filter: @escaping @MainActor () -> NamespaceFilter, interval: Duration = .seconds(5),
    fingerprint: @escaping @Sendable (NamespaceFilter) async -> [String]?
  ) async {
    // The fingerprint first: a change between the two reads then shows in the next poll, while the
    // other order would take the new state as the one the list already has.
    var last = await fingerprint(filter())
    await reload(filter: filter())
    while !Task.isCancelled {
      try? await Task.sleep(for: interval)
      guard !Task.isCancelled else { return }
      let current = filter()
      let next = await fingerprint(current)
      if let next, next != last {
        last = next
        await reload(filter: current)
      } else if last == nil {
        last = next
      }
    }
  }

  /// Removes a release and lists the releases again (`deleteReleaseInjectable`).
  public func remove(_ release: HelmRelease, filter: NamespaceFilter) async throws {
    try await api.delete(clusterId: clusterId, name: release.name, namespace: release.namespace)
    await reload(filter: filter)
  }
}

/// What the Helm objects of a cluster look like: the metadata of the Secrets and ConfigMaps labelled
/// `owner=helm`, which change whenever a release does (`release-object-stores`).
public enum HelmReleaseObjects {
  public static let labelSelector = "owner=helm"
  /// The media type of a list of metadata. The API server answers 406 to a list that asks for the
  /// type of a single object, and an empty watch to the reverse (`metadataListAccept`).
  public static let metadataListAccept = "application/json;as=PartialObjectMetadataList;g=meta.k8s.io;v=v1"

  /// The paths of the lists to read: the Secrets and ConfigMaps of each context namespace, or of the
  /// cluster when the filter shows every namespace.
  static func paths(filter: NamespaceFilter) -> [String] {
    let scopes = filter.hasSelectedAll ? [""] : filter.contextNamespaces.map { "/namespaces/\($0)" }
    return scopes.flatMap { scope in ["secrets", "configmaps"].map { "/api/v1\(scope)/\($0)" } }
  }

  /// One entry per object: its kind of list, namespace, name and resource version. Sorted, so that
  /// two reads of the same cluster give the same answer.
  public static func fingerprint(filter: NamespaceFilter, client: KubeClient) async -> [String]? {
    var entries: [String] = []
    for path in paths(filter: filter) {
      var token: String?
      repeat {
        let query =
          "labelSelector=\(encode(labelSelector))&limit=\(KubeClient.listPageSize)"
          + (token.map { "&continue=\(encode($0))" } ?? "")
        let request = KubeRequest(
          path: "\(KubeClient.apiBase)\(path)?\(query)", headers: ["Accept": metadataListAccept])
        guard let data = try? await client.send(request), let page = parse(data, path: path) else { return nil }
        entries += page.entries
        token = page.next
      } while token != nil
    }
    return entries.sorted()
  }

  /// A query value with everything but the unreserved characters escaped.
  static func encode(_ value: String) -> String {
    value.addingPercentEncoding(withAllowedCharacters: unreserved) ?? value
  }

  private static let unreserved = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))

  struct Page {
    var entries: [String]
    var next: String?
  }

  static func parse(_ data: Data, path: String) -> Page? {
    guard let list = try? JSONDecoder().decode(MetadataList.self, from: data) else { return nil }
    let entries = (list.items ?? []).map {
      "\(path)|\($0.metadata.namespace ?? "")|\($0.metadata.name)|\($0.metadata.resourceVersion ?? "")"
    }
    let next = list.metadata?.continue
    return Page(entries: entries, next: (next ?? "").isEmpty ? nil : next)
  }

  /// The API server sends `items: null` for an empty list of metadata.
  private struct MetadataList: Decodable {
    struct Meta: Decodable {
      var name: String
      var namespace: String?
      var resourceVersion: String?
    }
    struct Item: Decodable { var metadata: Meta }
    struct ListMeta: Decodable { var `continue`: String? }
    var items: [Item]?
    var metadata: ListMeta?
  }
}
