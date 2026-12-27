/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

/// The pages and kinds of the Storage section of the sidebar.
@MainActor
enum StorageResources {
  static var registrations: [ClusterResourceRegistration] {
    [
      PersistentVolumeClaimsResources.registrations,
      PersistentVolumesResources.registrations,
      StorageClassesResources.registrations,
    ].flatMap { $0 }
  }
}
