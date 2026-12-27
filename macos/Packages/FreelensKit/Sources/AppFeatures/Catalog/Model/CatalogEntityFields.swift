/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation
import SidecarClient

/// What the catalog reads of an entity besides what the shell keeps.
extension CatalogEntitySummary {
  /// The source, or `unknown`, as `getSource()` gives it.
  public var sourceText: String { source ?? "unknown" }

  /// Whether the entity can be opened, `status.enabled`, which defaults to `true`.
  public var isEnabled: Bool { json?["status"]?["enabled"]?.boolValue ?? true }

  /// The labels as `name=value`, as `KubeObject.stringifyLabels` writes them. `JSONValue` does not
  /// keep the order of the keys, so the keys that are array indices come first in numeric order,
  /// as in a JavaScript object, and the others follow in code point order.
  public var labelTexts: [String] {
    guard let labels = json?["metadata"]?["labels"]?.objectValue else { return [] }
    return Self.jsKeyOrder(labels.keys).compactMap { key in
      labels[key]?.stringValue.map { "\(key)=\($0)" }
    }
  }

  /// A string value of the metadata, such as `kubeVersion` or `distro` of a cluster.
  public func metadataString(_ key: String) -> String? {
    json?["metadata"]?[key]?.stringValue
  }

  static func jsKeyOrder(_ keys: some Collection<String>) -> [String] {
    let indices = keys.compactMap { key -> (String, UInt32)? in
      guard let number = UInt32(key), number < UInt32.max, String(number) == key else { return nil }
      return (key, number)
    }
    let indexKeys = Set(indices.map(\.0))
    let others = keys.filter { !indexKeys.contains($0) }.sorted {
      $0.unicodeScalars.map(\.value).lexicographicallyPrecedes($1.unicodeScalars.map(\.value))
    }
    return indices.sorted { $0.1 < $1.1 }.map(\.0) + others
  }
}
