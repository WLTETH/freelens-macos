/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation

/// The changes of the hotbar list that the palette makes. Each one is sent to main as any other
/// change of the hotbars.
extension ShellModel {
  /// Adds a hotbar at the end, with the name as typed, and makes it the active one when asked.
  public func addHotbar(name: String, setActive: Bool = true) {
    changeHotbars { store in
      let hotbar = Hotbar(name: name)
      store.hotbars.append(hotbar)
      if setActive {
        store.activeHotbarId = hotbar.id
      }
    }
  }

  public enum HotbarRemovalError: Error, LocalizedError {
    case lastHotbar

    public var errorDescription: String? { "Cannot remove the last hotbar" }
  }

  /// Removes a hotbar. The first hotbar left becomes the active one when the removed one was.
  public func removeHotbar(id: String) throws(HotbarRemovalError) {
    guard hotbarStore.hotbars.count >= 2 else { throw .lastHotbar }
    changeHotbars { store in
      store.hotbars.removeAll { $0.id == id }
      if store.activeHotbarId == id {
        store.activeHotbarId = store.hotbars.first?.id
      }
    }
  }

  public func renameHotbar(id: String, to name: String) {
    changeHotbars { store in
      guard let index = store.hotbars.firstIndex(where: { $0.id == id }) else { return }
      store.hotbars[index].name = name
    }
  }

  public func setActiveHotbar(id: String) {
    changeHotbars { store in
      guard store.hotbars.contains(where: { $0.id == id }) else { return }
      store.activeHotbarId = id
    }
  }

  /// The label of a hotbar in lists: its place counted from 1, a colon and its name.
  public func hotbarLabel(_ hotbar: Hotbar) -> String {
    let place = hotbarStore.hotbars.firstIndex { $0.id == hotbar.id }.map { "\($0 + 1)" } ?? "??"
    return "\(place): \(hotbar.name)"
  }
}
