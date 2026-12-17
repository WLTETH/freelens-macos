/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

/// The SF Symbols that stand for the Material icons the catalog, the welcome page and their
/// menus name.
enum MaterialSymbol {
  static func symbol(for material: String?) -> String {
    guard let material, !material.isEmpty else { return fallback }
    if let symbol = table[material] { return symbol }
    return EntityAvatarStyle.symbol(forMaterial: material)
  }

  /// The symbol of an icon that has no match.
  static let fallback = "questionmark.square.dashed"

  private static let table: [String: String] = [
    "add": "plus",
    "assignment": "doc.on.clipboard",
    "cloud_download": "square.and.arrow.down",
    "close": "xmark",
    "create_new_folder": "folder.badge.plus",
    "delete": "trash",
    "drag_indicator": "line.3.horizontal",
    "link": "link",
    "link_off": "bolt.slash",
    "navigate_next": "chevron.right",
    "note_add": "doc.badge.plus",
    "push_pin": "pin",
    "push_off": "pin.slash",
    "star": "star",
    "storefront": "storefront",
    "text_snippet": "doc.text",
    "warning_amber": "exclamationmark.triangle",
  ]
}
