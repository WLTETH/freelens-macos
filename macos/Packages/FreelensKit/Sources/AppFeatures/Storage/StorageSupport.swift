/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import DesignSystem
import Foundation
import KubeKit
import Observation
import Synchronization

/// What the storage lists and details share.
enum StorageStatus {
  /// The color of the status of a volume (`pv-status-colors`), by its lowercase name.
  static func tone(ofVolume phase: String) -> StatusTone? {
    switch phase.lowercased() {
    case "bound": .ok
    case "available": .success
    case "released": .warning
    case "failed": .error
    default: nil
    }
  }

  /// The color of the status of a claim (`pvc-status-colors`).
  static func tone(ofClaim phase: String) -> StatusTone? {
    switch phase.lowercased() {
    case "bound": .ok
    case "pending": .warning
    case "lost": .error
    default: nil
    }
  }

  /// The link of a storage class by name, which is cluster-wide. `nil` for a volume without one.
  static func storageClassLink(_ name: String) -> ResourceLink? {
    name.isEmpty ? nil : ResourceLink(resource: StorageClass.resource, name: name, namespace: nil)
  }
}

/// The pods that mount each claim, from the pod store of a cluster (`getPodsByPersistentVolumeClaim`).
/// A list reads it for its Pods column and for sorting and searching by it.
@MainActor
@Observable
final class ClaimPodIndex {
  /// Counts the changes of the index, so that a view that read it reads it again.
  private(set) var revision = 0
  private var podsByClaim: [String: [Pod]] = [:]
  @ObservationIgnored private var pods: [Pod] = []
  @ObservationIgnored private var claims: [PersistentVolumeClaim] = []
  @ObservationIgnored private var namedClaims: Set<String> = []
  @ObservationIgnored private var tasks: [Task<Void, Never>] = []

  func start(
    stores: ResourceStoreRegistry, pods podStore: KubeObjectStore<Pod>,
    claims claimStore: KubeObjectStore<PersistentVolumeClaim>
  ) {
    guard tasks.isEmpty else { return }
    tasks.append(
      Task { [weak self] in
        let watch = stores.watch(podStore)
        defer { watch.cancel() }
        for await snapshot in await podStore.updates() {
          guard let self else { return }
          self.apply(pods: snapshot.items)
        }
      })
    tasks.append(
      Task { [weak self] in
        let watch = stores.watch(claimStore)
        defer { watch.cancel() }
        for await snapshot in await claimStore.updates() {
          guard let self else { return }
          self.apply(claims: snapshot.items)
        }
      })
  }

  func apply(pods: [Pod]) {
    self.pods = pods
    rebuild()
  }

  func apply(claims: [PersistentVolumeClaim]) {
    self.claims = claims
    rebuild()
  }

  private func rebuild() {
    var byClaim: [String: [Pod]] = [:]
    for pod in pods {
      var seen = Set<String>()
      for volume in pod.volumes {
        guard let claim = volume.claimName, seen.insert(claim).inserted else { continue }
        byClaim[Self.key(namespace: pod.namespace, claim: claim), default: []].append(pod)
      }
    }
    podsByClaim = byClaim
    let named = Dictionary(
      claims.map { ($0.id, (byClaim[Self.key(namespace: $0.namespace, claim: $0.name)] ?? []).map(\.name)) },
      uniquingKeysWith: { first, _ in first })
    ClaimPodNames.shared.replace(namedClaims, with: named)
    namedClaims = Set(named.keys)
    revision += 1
  }

  /// The pods of the namespace of the claim that mount it.
  func pods(of claim: PersistentVolumeClaim) -> [Pod] {
    podsByClaim[Self.key(namespace: claim.namespace, claim: claim.name)] ?? []
  }

  nonisolated static func key(namespace: String?, claim: String) -> String { "\(namespace ?? "")/\(claim)" }

  /// The index of a session. It starts watching the pods and the claims when first asked for.
  static func index(for session: ClusterSession) -> ClaimPodIndex {
    entries = entries.filter { $0.value.session != nil }
    let id = ObjectIdentifier(session)
    if let entry = entries[id], entry.session === session { return entry.index }
    let index = ClaimPodIndex()
    entries[id] = Entry(session: session, index: index)
    index.start(
      stores: session.stores, pods: session.pods, claims: PersistentVolumeClaimsResources.kind.store(in: session))
    return index
  }

  private struct Entry {
    weak var session: ClusterSession?
    let index: ClaimPodIndex
  }

  private static var entries: [ObjectIdentifier: Entry] = [:]
}

/// The pod names of each claim by its uid, readable from any thread: a sort key and a search filter
/// read them off the main actor. The uids of two clusters do not collide.
final class ClaimPodNames: Sendable {
  static let shared = ClaimPodNames()

  private let value = Mutex<[String: [String]]>([:])

  func replace(_ old: Set<String>, with names: [String: [String]]) {
    value.withLock { value in
      for id in old { value[id] = nil }
      value.merge(names) { _, new in new }
    }
  }

  func names(of claim: PersistentVolumeClaim) -> [String] {
    value.withLock { $0[claim.id] ?? [] }
  }
}
