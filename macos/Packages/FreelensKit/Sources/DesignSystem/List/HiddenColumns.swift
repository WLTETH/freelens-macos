/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation

/// The columns a user hid, per list. Mirrors the `hiddenTableColumns` preference.
///
/// It encodes as the stored preference does, a list of `[tableId, [columnId, …]]` pairs, and
/// leaves out lists with no hidden column.
public struct HiddenColumns: Equatable, Sendable {
  public private(set) var tables: [String: Set<String>]

  public init(_ tables: [String: Set<String>] = [:]) {
    self.tables = tables
  }

  /// Whether the list has a stored choice at all, even one that hides nothing.
  public func hasChoice(for tableId: String) -> Bool {
    tables[tableId] != nil
  }

  /// Whether any of the columns is hidden. A column hidden together with another one passes
  /// both ids.
  public func isHidden(tableId: String, columns: [String?]) -> Bool {
    guard let hidden = tables[tableId] else {
      return false
    }
    return columns.contains { $0.map(hidden.contains) ?? false }
  }

  public mutating func toggle(tableId: String, column: String) {
    var hidden = tables[tableId] ?? []
    if hidden.remove(column) == nil {
      hidden.insert(column)
    }
    tables[tableId] = hidden
  }

  public mutating func set(tableId: String, hidden: Set<String>) {
    tables[tableId] = hidden
  }

  /// Stores the default hidden columns of a list the first time it shows.
  public mutating func applyDefaults(tableId: String, hidden: Set<String>) {
    if tables[tableId] == nil {
      tables[tableId] = hidden
    }
  }

  public func hidden(in tableId: String) -> Set<String> {
    tables[tableId] ?? []
  }
}

extension HiddenColumns: Codable {
  private struct Entry: Codable {
    let tableId: String
    let columns: [String]

    init(tableId: String, columns: [String]) {
      self.tableId = tableId
      self.columns = columns
    }

    init(from decoder: any Decoder) throws {
      var container = try decoder.unkeyedContainer()
      tableId = try container.decode(String.self)
      columns = try container.decode([String].self)
    }

    func encode(to encoder: any Encoder) throws {
      var container = encoder.unkeyedContainer()
      try container.encode(tableId)
      try container.encode(columns)
    }
  }

  public init(from decoder: any Decoder) throws {
    let container = try decoder.singleValueContainer()
    if container.decodeNil() {
      self.init()
      return
    }
    let entries = try container.decode([Entry].self)
    self.init(Dictionary(entries.map { ($0.tableId, Set($0.columns)) }, uniquingKeysWith: { $1 }))
  }

  public func encode(to encoder: any Encoder) throws {
    var container = encoder.singleValueContainer()
    let entries = tables.keys.sorted().compactMap { tableId -> Entry? in
      guard let columns = tables[tableId], !columns.isEmpty else {
        return nil
      }
      return Entry(tableId: tableId, columns: columns.sorted())
    }
    try container.encode(entries)
  }
}
