/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import DesignSystem
import Foundation
import KubeKit
import SwiftUI

/// The persistent volumes of a cluster: the list at `/persistent-volumes` (`PersistentVolumes`) and
/// the details of a volume (`PersistentVolumeDetails`).
@MainActor
enum PersistentVolumesResources {
  static let path = "/persistent-volumes"

  static var registrations: [ClusterResourceRegistration] {
    [.list(path, list)]
  }

  /// The ids of the columns, as `columnId` of `volumes.tsx`.
  enum Column {
    static let name = "name"
    static let storageClass = "storage-class"
    static let capacity = "capacity"
    static let claim = "claim"
    static let status = "status"
    static let age = "age"
  }

  static var kind: ResourceKind<PersistentVolume> {
    ResourceKind(
      PersistentVolume.self,
      details: { volume, context in AnyView(PersistentVolumeDetailsSection(volume: volume, context: context)) })
  }

  static var list: ResourceList<PersistentVolume> {
    ResourceList(
      kind: kind, title: "Persistent Volumes", tableId: "storage_volumes",
      searchFilters: [{ $0.searchFields }, { [$0.claimRefName] }], isConfigurable: true, columns: columns)
  }

  static func columns(_ context: ResourceContext) -> [ResourceColumn<PersistentVolume>] {
    [
      .text(id: Column.name, title: "Name", minWidth: 120, idealWidth: 240) { $0.name },
      ResourceColumn(
        id: Column.storageClass, title: "Storage Class", minWidth: 100, idealWidth: 160,
        sortKey: { .text($0.storageClassName) }
      ) { volume in
        let name = volume.spec?.storageClassName ?? ""
        ResourceCells.link(name, to: StorageStatus.storageClassLink(name), context: context)
      },
      ResourceColumn(
        id: Column.capacity, title: "Capacity", minWidth: 60, idealWidth: 90, sortKey: { .number($0.capacityBytes) }
      ) { ResourceCells.text($0.capacity ?? "") },
      ResourceColumn(id: Column.claim, title: "Claim", minWidth: 100, idealWidth: 200) { volume in
        if let claim = volume.spec?.claimRef, let name = claim.name {
          ResourceCells.link(name, to: claimLink(claim), context: context)
        }
      },
      .age(id: Column.age),
      ResourceColumn(
        id: Column.status, title: "Status", minWidth: 70, idealWidth: 90, sortKey: { .text($0.phase) }
      ) { volume in
        ResourceCells.status(volume.phase, tone: StorageStatus.tone(ofVolume: volume.phase))
      },
    ]
  }

  /// The link of the claim a volume is bound to.
  static func claimLink(_ claim: ObjectReference) -> ResourceLink? {
    guard let name = claim.name, !name.isEmpty else { return nil }
    return ResourceLink(resource: PersistentVolumeClaim.resource, name: name, namespace: claim.namespace)
  }
}

/// The details of a volume, after its metadata.
struct PersistentVolumeDetailsSection: View {
  let volume: PersistentVolume
  let context: ResourceContext

  var body: some View {
    let spec = volume.spec
    DetailRow("Capacity", value: spec?.capacity?["storage"])
    if let options = spec?.mountOptions {
      DetailRow("Mount Options", value: options.joined(separator: ", "))
    }
    DetailRow("Access Modes", value: spec?.accessModes?.joined(separator: ", "))
    DetailRow("Reclaim Policy", value: spec?.persistentVolumeReclaimPolicy)
    DetailRow("Storage Class Name") {
      let name = spec?.storageClassName ?? ""
      ResourceCells.link(name, to: StorageStatus.storageClassLink(name), context: context)
    }
    DetailRow("Status") { Badge(volume.phase) }
    if let nfs = spec?.nfs {
      DetailSectionTitle("Network File System")
      DetailRow(ConfigText.startCase("path"), value: nfs.path)
      DetailRow(ConfigText.startCase("server"), value: nfs.server)
    }
    if let flex = spec?.flexVolume {
      DetailSectionTitle("FlexVolume")
      DetailRow("Driver", value: flex.driver)
      ForEach(JSKeyOrder.entries(flex.options ?? [:]), id: \.key) { option in
        DetailRow(ConfigText.startCase(option.key), value: option.value)
      }
    }
    if let claim = spec?.claimRef {
      DetailSectionTitle("Claim")
      DetailRow("Type", value: claim.kind)
      DetailRow("Name") {
        ResourceCells.link(
          claim.name ?? "", to: PersistentVolumesResources.claimLink(claim), context: context)
      }
      DetailRow("Namespace", value: claim.namespace)
    }
  }
}
