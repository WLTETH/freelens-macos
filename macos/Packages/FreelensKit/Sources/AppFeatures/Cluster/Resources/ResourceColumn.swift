/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import DesignSystem
import Foundation
import KubeKit
import SwiftUI

/// One column of a list of objects.
@MainActor
public struct ResourceColumn<T: KubeModel> {
  /// Identifies the column in the stored sort and hidden columns, as the `id` of the Electron column.
  public var id: String
  public var title: String
  /// Another column this one hides and shows with.
  public var showWithColumn: String?
  public var minWidth: CGFloat?
  public var idealWidth: CGFloat?
  public var maxWidth: CGFloat?
  /// The value the column sorts by (`sortingCallbacks`). `nil` makes the column not sortable.
  public var sortKey: (@Sendable (T) -> SortKey)?
  let content: (T) -> AnyView

  public init<Content: View>(
    id: String, title: String, showWithColumn: String? = nil, minWidth: CGFloat? = nil, idealWidth: CGFloat? = nil,
    maxWidth: CGFloat? = nil, sortKey: (@Sendable (T) -> SortKey)? = nil, @ViewBuilder content: @escaping (T) -> Content
  ) {
    self.id = id
    self.title = title
    self.showWithColumn = showWithColumn
    self.minWidth = minWidth
    self.idealWidth = idealWidth
    self.maxWidth = maxWidth
    self.sortKey = sortKey
    self.content = { AnyView(content($0)) }
  }

  /// A column that shows a text in one line, with the full text as its tooltip, and sorts by it.
  public static func text(
    id: String, title: String, minWidth: CGFloat? = nil, idealWidth: CGFloat? = nil, maxWidth: CGFloat? = nil,
    sortable: Bool = true, value: @escaping @Sendable (T) -> String
  ) -> ResourceColumn {
    let sortKey: (@Sendable (T) -> SortKey)? = sortable ? { @Sendable object in SortKey.text(value(object)) } : nil
    return ResourceColumn(
      id: id, title: title, minWidth: minWidth, idealWidth: idealWidth, maxWidth: maxWidth, sortKey: sortKey
    ) { (object: T) in
      ResourceCells.text(value(object))
    }
  }

  /// The Name column: the name, sorted by it.
  public static func name(title: String = "Name") -> ResourceColumn {
    text(id: "name", title: title, minWidth: 120, idealWidth: 240) { $0.name }
  }

  /// The Namespace column: a badge that selects the namespace alone in the filter.
  public static func namespace(context: ResourceContext) -> ResourceColumn {
    ResourceColumn(id: "namespace", title: "Namespace", minWidth: 80, idealWidth: 140, sortKey: { .text($0.namespace ?? "") })
    { object in
      ResourceCells.namespaceBadge(object.namespace ?? "", context: context)
    }
  }

  /// The Age column, which keeps counting, sorted with the newest first in ascending order
  /// (`-getCreationTimestamp()`).
  public static func age(id: String = "age", title: String = "Age") -> ResourceColumn {
    ResourceColumn(id: id, title: title, minWidth: 50, idealWidth: 70, sortKey: { .number(-ResourceSort.creation($0)) }) {
      object in
      AgeText(creationTimestamp: object.metadata.creationTimestamp)
    }
  }

  /// The Controlled By column: a link per owner of the object.
  public static func owners(context: ResourceContext) -> ResourceColumn {
    ResourceColumn(
      id: "owners", title: "Controlled By", minWidth: 80, idealWidth: 120,
      sortKey: { .list($0.ownerReferences.map { .text($0.kind) }) }
    ) { object in
      ResourceCells.ownerLinks(object, context: context)
    }
  }

  func listColumn() -> ListColumn<ResourceRow<T>> {
    let sortKey = sortKey
    let content = content
    return ListColumn(
      id: id, title: title, showWithColumn: showWithColumn, minWidth: minWidth, idealWidth: idealWidth,
      maxWidth: maxWidth, sortKey: sortKey.map { key in { @Sendable row in key(row.object) } }
    ) { row in
      content(row.object)
    }
  }
}

/// One row of a list: an object, identified as `getId()` does.
public struct ResourceRow<T: KubeModel>: Identifiable, Sendable {
  public let object: T
  public var id: String { object.id }
}

/// Sort keys that several lists use.
public enum ResourceSort {
  /// `getCreationTimestamp()` in milliseconds: an object without a creation time counts as now.
  public static func creation<T: KubeModel>(_ object: T, now: Date = Date()) -> Double {
    (object.creationDate ?? now).timeIntervalSince1970 * 1000
  }

  /// The time of a timestamp in milliseconds, or `nil` when it is missing or does not parse.
  public static func milliseconds(_ timestamp: String?) -> Double? {
    timestamp.flatMap(ResourceTime.parse).map { $0.timeIntervalSince1970 * 1000 }
  }
}

/// The cells that several lists and details use.
@MainActor
public enum ResourceCells {
  /// A text in one line, with the full text as its tooltip (`WithTooltip`).
  public static func text(_ value: String) -> some View {
    Text(value)
      .lineLimit(1)
      .truncationMode(.tail)
      .help(value)
  }

  /// A text in the color of a status, such as a warning.
  public static func status(_ value: String, tone: StatusTone?) -> some View {
    text(value)
      .foregroundStyle(tone.map { AnyShapeStyle($0.text) } ?? AnyShapeStyle(.primary))
  }

  /// The namespace of an object, which selects it alone in the namespace filter
  /// (`NamespaceSelectBadge`).
  public static func namespaceBadge(_ namespace: String, context: ResourceContext) -> some View {
    Button {
      context.filterByNamespace(namespace)
    } label: {
      Badge(namespace, size: .small, isFlat: true, isExpandable: false)
    }
    .buttonStyle(.plain)
    .help("Set global namespace filter to: \(namespace)")
    .accessibilityHint("Shows this namespace alone")
  }

  /// A link that opens the details of another object, such as the object of an event.
  public static func link(_ title: String, to link: ResourceLink?, help: String? = nil, context: ResourceContext)
    -> some View
  {
    Button {
      if let link { context.showDetails(link.path) }
    } label: {
      Text(title)
        .lineLimit(1)
        .truncationMode(.tail)
        .foregroundStyle(link == nil ? AnyShapeStyle(.primary) : AnyShapeStyle(.link))
    }
    .buttonStyle(.plain)
    .disabled(link == nil)
    .help(help ?? title)
  }

  /// A link to each owner of the object, named by its kind, with its name as the tooltip.
  public static func ownerLinks<T: KubeModel>(_ object: T, context: ResourceContext) -> some View {
    HStack(spacing: 6) {
      ForEach(Array(object.ownerReferences.enumerated()), id: \.offset) { _, owner in
        link(
          owner.kind,
          to: context.link(
            kind: owner.kind, apiVersion: owner.apiVersion, name: owner.name, parentNamespace: object.namespace),
          help: owner.name, context: context)
      }
    }
  }
}

enum ResourceTime {
  static func parse(_ value: String) -> Date? {
    let plain = ISO8601DateFormatter()
    if let date = plain.date(from: value) { return date }
    let fractional = ISO8601DateFormatter()
    fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    return fractional.date(from: value)
  }
}
