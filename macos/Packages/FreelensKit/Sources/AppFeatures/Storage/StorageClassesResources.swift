/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import DesignSystem
import Foundation
import KubeKit
import SwiftUI

/// The storage classes of a cluster: the list at `/storage-classes` (`StorageClasses`) and the
/// details of a class (`StorageClassDetails`).
@MainActor
enum StorageClassesResources {
  static let path = "/storage-classes"

  static var registrations: [ClusterResourceRegistration] {
    [.list(path, list)]
  }

  /// The ids of the columns, as `columnId` of `storage-classes.tsx`.
  enum Column {
    static let name = "name"
    static let age = "age"
    static let provisioner = "provision"
    static let isDefault = "default"
    static let reclaimPolicy = "reclaim"
  }

  static var kind: ResourceKind<StorageClass> {
    ResourceKind(
      StorageClass.self,
      details: { storageClass, context in
        AnyView(StorageClassDetailsSection(storageClass: storageClass, context: context))
      })
  }

  static var list: ResourceList<StorageClass> {
    ResourceList(
      kind: kind, title: "Storage Classes", tableId: "storage_classes",
      searchFilters: [{ $0.searchFields }, { [$0.provisioner ?? ""] }], isConfigurable: true, columns: columns)
  }

  static func columns(_ context: ResourceContext) -> [ResourceColumn<StorageClass>] {
    [
      .text(id: Column.name, title: "Name", minWidth: 120, idealWidth: 240) { $0.name },
      .text(id: Column.provisioner, title: "Provisioner", minWidth: 120, idealWidth: 220) { $0.provisioner ?? "" },
      .text(id: Column.reclaimPolicy, title: "Reclaim Policy", minWidth: 80, idealWidth: 120) { $0.reclaimPolicy },
      ResourceColumn(id: Column.isDefault, title: "Default", minWidth: 50, idealWidth: 70) { storageClass in
        if storageClass.isDefault { Text("Yes") }
      },
      .age(id: Column.age),
    ]
  }

  /// The volumes of a class, by its name (`getByStorageClass`).
  static func volumes(of storageClass: StorageClass, in volumes: [PersistentVolume]) -> [PersistentVolume] {
    volumes.filter { $0.storageClassName == storageClass.name }
  }
}

/// The details of a storage class, after its metadata, with the volumes that use it.
struct StorageClassDetailsSection: View {
  let storageClass: StorageClass
  let context: ResourceContext
  @State private var watched = WorkloadWatchedObjects<PersistentVolume>()

  var body: some View {
    if let provisioner = storageClass.provisioner, !provisioner.isEmpty {
      DetailRow("Provisioner") { Badge(provisioner) }
    }
    DetailRow("Volume Binding Mode", value: storageClass.bindingMode)
    DetailRow("Reclaim Policy", value: storageClass.reclaimPolicy)
    if let options = storageClass.mountOptions {
      DetailRow("Mount Options", value: options.joined(separator: ", "))
    }
    if let parameters = storageClass.parameters {
      DetailSectionTitle("Parameters")
      ForEach(JSKeyOrder.entries(parameters), id: \.key) { parameter in
        DetailRow(ConfigText.startCase(parameter.key), value: parameter.value)
      }
    }
    StorageClassVolumes(
      volumes: StorageClassesResources.volumes(of: storageClass, in: watched.items), isLoaded: watched.isLoaded,
      context: context
    )
    .task(id: storageClass.id) {
      await watched.run(store: PersistentVolumesResources.kind.store(in: context.session), session: context.session)
    }
  }
}

/// The volumes of a storage class as a table that sorts by name, capacity or status
/// (`VolumeDetailsList`). A click on a row opens the details of the volume.
struct StorageClassVolumes: View {
  let volumes: [PersistentVolume]
  let isLoaded: Bool
  let context: ResourceContext
  @State private var sort: Column = .name

  enum Column: CaseIterable {
    case name, capacity, status

    var title: String {
      switch self {
      case .name: "Name"
      case .capacity: "Capacity"
      case .status: "Status"
      }
    }
  }

  var body: some View {
    if volumes.isEmpty {
      if !isLoaded {
        ProgressView().frame(maxWidth: .infinity).accessibilityLabel("Loading")
      }
    } else {
      DetailSectionTitle("Persistent Volumes")
      Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 6) {
        GridRow {
          ForEach(Column.allCases, id: \.self) { column in
            Button(column.title) { sort = column }
              .buttonStyle(.plain)
              .foregroundStyle(.secondary)
              .accessibilityAddTraits(sort == column ? .isSelected : [])
          }
        }
        Divider()
        ForEach(Self.sorted(volumes, by: sort), id: \.id) { volume in
          GridRow {
            ResourceCells.link(
              volume.name, to: ResourceLink(resource: PersistentVolume.resource, name: volume.name, namespace: nil),
              context: context)
            Text(volume.capacity ?? "")
            Text(volume.phase)
              .foregroundStyle(
                StorageStatus.tone(ofVolume: volume.phase).map { AnyShapeStyle($0.text) } ?? AnyShapeStyle(.primary))
          }
        }
      }
      .padding(.vertical, 4)
    }
  }

  /// The order of the table: `VolumeDetailsList` starts by name, descending. The capacity sorts as
  /// text, as the table sorts by `getCapacity()`.
  static func sorted(_ volumes: [PersistentVolume], by column: Column) -> [PersistentVolume] {
    switch column {
    case .name: ListSorting.sorted(volumes, by: { .text($0.name) }, direction: .desc)
    case .capacity: ListSorting.sorted(volumes, by: { .text($0.capacity ?? "") }, direction: .asc)
    case .status: ListSorting.sorted(volumes, by: { .text($0.phase) }, direction: .asc)
    }
  }
}
