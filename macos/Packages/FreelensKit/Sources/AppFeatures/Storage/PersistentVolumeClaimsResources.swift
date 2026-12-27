/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import DesignSystem
import Foundation
import KubeKit
import SwiftUI

/// The persistent volume claims of a cluster: the list at `/persistent-volume-claims`
/// (`PersistentVolumeClaims`) and the details of a claim (`PersistentVolumeClaimDetails`).
@MainActor
enum PersistentVolumeClaimsResources {
  static let path = "/persistent-volume-claims"

  static var registrations: [ClusterResourceRegistration] {
    [.list(path, list)]
  }

  /// The ids of the columns, as `columnId` of `volume-claims.tsx`.
  enum Column {
    static let name = "name"
    static let namespace = "namespace"
    static let pods = "pods"
    static let size = "size"
    static let storageClass = "storage-class"
    static let status = "status"
    static let age = "age"
  }

  static var kind: ResourceKind<PersistentVolumeClaim> {
    ResourceKind(
      PersistentVolumeClaim.self,
      details: { claim, context in AnyView(PersistentVolumeClaimDetailsSection(claim: claim, context: context)) })
  }

  static var list: ResourceList<PersistentVolumeClaim> {
    ResourceList(
      kind: kind, title: "Persistent Volume Claims", tableId: "storage_volume_claims",
      searchFilters: [{ $0.searchFields }, { ClaimPodNames.shared.names(of: $0) }], isConfigurable: true, columns: columns)
  }

  static func columns(_ context: ResourceContext) -> [ResourceColumn<PersistentVolumeClaim>] {
    let index = ClaimPodIndex.index(for: context.session)
    // Reading the revision makes the page read the columns again when the pods change.
    _ = index.revision
    return columns(context, index: index)
  }

  static func columns(
    _ context: ResourceContext, index: ClaimPodIndex
  ) -> [ResourceColumn<PersistentVolumeClaim>] {
    [
      .text(id: Column.name, title: "Name", minWidth: 120, idealWidth: 240) { $0.name },
      ResourceColumn(
        id: Column.namespace, title: "Namespace", minWidth: 80, idealWidth: 140, sortKey: { .text($0.namespace ?? "") }
      ) { ResourceCells.namespaceBadge($0.namespace ?? "", context: context) },
      ResourceColumn(
        id: Column.storageClass, title: "Storage class", minWidth: 100, idealWidth: 160,
        sortKey: { .optional($0.spec?.storageClassName) }
      ) { claim in
        let name = claim.spec?.storageClassName ?? ""
        ResourceCells.link(name, to: StorageStatus.storageClassLink(name), context: context)
      },
      ResourceColumn(
        id: Column.size, title: "Size", minWidth: 60, idealWidth: 90,
        sortKey: { .number(KubeQuantity.bytes($0.storage) ?? 0) }
      ) { ResourceCells.text($0.storage) },
      ResourceColumn(
        id: Column.pods, title: "Pods", minWidth: 100, idealWidth: 200,
        sortKey: { claim in .list(ClaimPodNames.shared.names(of: claim).map { .text($0) }) }
      ) { claim in
        ClaimPodLinks(pods: index.pods(of: claim), context: context)
      },
      .age(id: Column.age),
      ResourceColumn(
        id: Column.status, title: "Status", minWidth: 70, idealWidth: 90, sortKey: { .text($0.phase) }
      ) { claim in
        ResourceCells.status(claim.phase, tone: StorageStatus.tone(ofClaim: claim.phase))
      },
    ]
  }
}

/// The pods of a claim as links, each opening its details.
struct ClaimPodLinks: View {
  let pods: [Pod]
  let context: ResourceContext

  var body: some View {
    HStack(spacing: 6) {
      ForEach(pods, id: \.id) { pod in
        ResourceCells.link(
          pod.name, to: ResourceLink(resource: Pod.resource, name: pod.name, namespace: pod.namespace),
          context: context)
      }
    }
    .help(pods.map(\.name).joined(separator: ", "))
  }
}

/// The details of a claim, after its metadata.
struct PersistentVolumeClaimDetailsSection: View {
  let claim: PersistentVolumeClaim
  let context: ResourceContext

  var body: some View {
    let pods = ClaimPodIndex.index(for: context.session).pods(of: claim)
    DetailRow("Access Modes", value: claim.spec?.accessModes?.joined(separator: ", "))
    DetailRow("Storage Class Name") {
      let name = claim.spec?.storageClassName ?? ""
      ResourceCells.link(name, to: StorageStatus.storageClassLink(name), context: context)
    }
    DetailRow("Storage", value: claim.storage)
    DetailRow("Pods") { ClaimPodLinks(pods: pods, context: context) }
    DetailRow("Status", value: claim.phase)
    DetailSectionTitle("Selector")
    DetailLabelsRow("Match Labels", labels: claim.matchLabels)
    DetailRow("Match Expressions") {
      VStack(alignment: .leading, spacing: 0) {
        ForEach(Array(claim.matchExpressions.enumerated()), id: \.offset) { _, expression in
          DetailRow("Key", value: expression.key)
          DetailRow("Operator", value: expression.operator)
          DetailRow("Values", value: expression.values?.joined(separator: ", "))
        }
      }
    }
  }
}
