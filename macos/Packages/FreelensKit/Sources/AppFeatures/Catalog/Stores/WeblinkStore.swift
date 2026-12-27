/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation
import SidecarClient

/// The web links the user added, which main keeps in `lens-weblink-store` and turns into WebLink
/// entities of the catalog.
@MainActor
public struct WeblinkStore {
  public static let configName = "lens-weblink-store"
  let store: SyncedCoreStore

  /// Adds a web link, as `addWeblink` does: an empty name takes the address.
  public func add(name: String, url: String, id: String = UUID().uuidString.lowercased()) {
    store.update { state in
      var weblinks = state["weblinks"]?.arrayValue ?? []
      guard !weblinks.contains(where: { $0["id"]?.stringValue == id }) else { return }
      weblinks.append(["id": .string(id), "name": .string(name.isEmpty ? url : name), "url": .string(url)])
      state.set("weblinks", to: .array(weblinks))
    }
  }

  public func remove(id: String) {
    store.update { state in
      let weblinks = state["weblinks"]?.arrayValue ?? []
      state.set("weblinks", to: .array(weblinks.filter { $0["id"]?.stringValue != id }))
    }
  }
}
