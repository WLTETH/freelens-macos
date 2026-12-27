/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import DesignSystem
import Foundation
import KubeKit
import SwiftUI

/// Text and link helpers that the network details share.
enum NetworkText {
  /// A dash for a value that is missing or empty, as an empty `DrawerItem`.
  static func orDash(_ value: String?) -> String { value.flatMap { $0.isEmpty ? nil : $0 } ?? "-" }

  /// The link of an object a reference names, in the namespace of the object that holds it.
  @MainActor
  static func link(of reference: ObjectReference, parentNamespace: String?, context: ResourceContext) -> ResourceLink? {
    context.link(
      kind: reference.kind, apiVersion: reference.apiVersion, name: reference.name, namespace: reference.namespace,
      parentNamespace: parentNamespace)
  }

  /// The link of the self link of an object, which the details panel opens.
  static func selfLink<T: KubeModel>(of object: T) -> String {
    object.selfLink ?? T.resource.selfLink(name: object.name, namespace: object.namespace)
  }
}

/// One column of a table in the details panel.
@MainActor
struct NetworkTableColumn<Row> {
  let id: String
  let title: String
  /// The value a click on the header sorts by. `nil` makes the column not sortable.
  var sortKey: (@Sendable (Row) -> SortKey)?
  let content: (Row) -> AnyView

  init<Content: View>(
    _ id: String, _ title: String, sortKey: (@Sendable (Row) -> SortKey)? = nil,
    @ViewBuilder content: @escaping (Row) -> Content
  ) {
    self.id = id
    self.title = title
    self.sortKey = sortKey
    self.content = { AnyView(content($0)) }
  }

  /// A column of plain text with its tooltip.
  static func text(
    _ id: String, _ title: String, sortKey: (@Sendable (Row) -> SortKey)? = nil, value: @escaping (Row) -> String
  ) -> NetworkTableColumn {
    NetworkTableColumn(id, title, sortKey: sortKey) { ResourceCells.text(value($0)) }
  }
}

/// A small table in the details panel (`Table` with a flat head in the Electron app): a header, and
/// rows that the user sorts by clicking a header that has a sort.
struct NetworkTable<Row>: View {
  let columns: [NetworkTableColumn<Row>]
  let rows: [Row]
  @State private var sort: ListSortParams

  init(columns: [NetworkTableColumn<Row>], rows: [Row], defaultSort: ListSortParams = ListSortParams()) {
    self.columns = columns
    self.rows = rows
    _sort = State(initialValue: defaultSort)
  }

  /// The rows in the order of a sort; the order of the object when there is none.
  static func sorted(_ rows: [Row], columns: [NetworkTableColumn<Row>], by sort: ListSortParams) -> [Row] {
    guard let id = sort.sortBy, let key = columns.first(where: { $0.id == id })?.sortKey else { return rows }
    return ListSorting.sorted(rows, by: key, direction: sort.orderBy ?? .asc)
  }

  var body: some View {
    Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 6) {
      GridRow {
        ForEach(columns, id: \.id) { column in
          if column.sortKey != nil {
            Button {
              sort = sort.toggled(column: column.id)
            } label: {
              HStack(spacing: 2) {
                Text(column.title)
                if sort.sortBy == column.id {
                  Image(systemName: sort.orderBy == .desc ? "chevron.down" : "chevron.up").imageScale(.small)
                }
              }
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Sort by \(column.title)")
          } else {
            Text(column.title)
          }
        }
      }
      .foregroundStyle(.secondary)
      Divider()
      ForEach(Array(Self.sorted(rows, columns: columns, by: sort).enumerated()), id: \.offset) { _, row in
        GridRow {
          ForEach(columns, id: \.id) { column in
            column.content(row).gridColumnAlignment(.leading)
          }
        }
      }
    }
    .textSelection(.enabled)
    .padding(.vertical, 4)
  }
}

/// A group of lines under a name, such as the selectors of a network policy.
struct NetworkBulletRow: View {
  let name: String
  let lines: [String]

  var body: some View {
    DetailRow(name) {
      VStack(alignment: .leading, spacing: 2) {
        ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
          Text(line)
        }
      }
    }
  }
}
