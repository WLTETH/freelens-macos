/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import DesignSystem
import Foundation
import KubeKit
import SwiftUI

/// The events of a cluster: the list at `/events` (`Events` of the Electron app) and the details of
/// an event (`EventDetails`).
@MainActor
enum EventsResources {
  static let path = "/events"

  static var registrations: [ClusterResourceRegistration] {
    [.list(path, list)]
  }

  /// The ids of the columns, as `columnId` of `events.tsx`.
  enum Column {
    static let type = "type"
    static let message = "message"
    static let namespace = "namespace"
    static let object = "object"
    static let source = "source"
    static let count = "count"
    static let age = "age"
    static let lastSeen = "last-seen"
  }

  /// The event store of the session: at most 1000 events per request, the latest first.
  static var kind: ResourceKind<KubeEvent> {
    ResourceKind(KubeEvent.self, details: { event, context in AnyView(EventDetailsSection(event: event, context: context)) })
  }

  static var list: ResourceList<KubeEvent> {
    ResourceList(
      kind: kind, title: "Events", tableId: "events",
      searchFilters: [
        { $0.searchFields },
        { [$0.message ?? ""] },
        { [$0.sourceText] },
        { [$0.involvedObject?.name ?? ""] },
      ],
      defaultSort: ListSortParams(sortBy: Column.age, orderBy: .asc), isConfigurable: true, isSelectable: false,
      info: { _ in
        AnyView(
          Image(systemName: "questionmark.circle")
            .help("Limited to \(eventLimit)")
            .accessibilityLabel("Limited to \(eventLimit)"))
      },
      columns: columns)
  }

  /// The `limit` of the event store.
  static let eventLimit = 1000

  static func columns(_ context: ResourceContext) -> [ResourceColumn<KubeEvent>] {
    [
      ResourceColumn(id: Column.type, title: "Type", minWidth: 60, idealWidth: 80, sortKey: { .optional($0.type) }) {
        ResourceCells.text($0.type ?? "")
      },
      ResourceColumn(id: Column.message, title: "Message", minWidth: 160, idealWidth: 360) { event in
        ResourceCells.status(event.message ?? "", tone: event.isWarning ? .error : nil)
      },
      ResourceColumn(
        id: Column.namespace, title: "Namespace", minWidth: 80, idealWidth: 120, sortKey: { .text($0.namespace ?? "") }
      ) { event in
        ResourceCells.namespaceBadge(event.namespace ?? "", context: context)
      },
      ResourceColumn(
        id: Column.object, title: "Involved Object", minWidth: 120, idealWidth: 220,
        sortKey: { .optional($0.involvedObject?.name) }
      ) { event in
        let object = event.involvedObject
        ResourceCells.link(
          "\(object?.kind ?? ""): \(object?.name ?? "")", to: involvedObjectLink(event, context: context),
          context: context)
      },
      ResourceColumn(id: Column.source, title: "Source", minWidth: 80, idealWidth: 160) {
        ResourceCells.text($0.sourceText)
      },
      ResourceColumn(
        id: Column.count, title: "Count", minWidth: 40, idealWidth: 50, sortKey: { .number(Double($0.totalCount)) }
      ) {
        Text(String($0.totalCount))
      },
      .age(id: Column.age),
      ResourceColumn(
        id: Column.lastSeen, title: "Last Seen", minWidth: 50, idealWidth: 80, sortKey: { lastSeenSortKey($0) }
      ) { event in
        AgeText(creationTimestamp: event.lastTimestamp)
      },
    ]
  }

  /// `lastTimestamp ? -time : 0`.
  nonisolated static func lastSeenSortKey(_ event: KubeEvent) -> SortKey {
    .number(ResourceSort.milliseconds(event.lastTimestamp).map { -$0 } ?? 0)
  }

  static func involvedObjectLink(_ event: KubeEvent, context: ResourceContext) -> ResourceLink? {
    let object = event.involvedObject
    return context.link(
      kind: object?.kind, apiVersion: object?.apiVersion, name: object?.name, namespace: object?.namespace,
      parentNamespace: event.namespace)
  }
}

/// The details of an event, after its metadata (`EventDetails`).
struct EventDetailsSection: View {
  let event: KubeEvent
  let context: ResourceContext

  var body: some View {
    let object = event.involvedObject
    DetailRow("Message", value: event.message)
    DetailRow("Reason", value: event.reason)
    DetailRow("Source", value: event.sourceText)
    DetailRow("First seen") { ResourceTimestampText(timestamp: event.firstTimestamp) }
    DetailRow("Last seen") { ResourceTimestampText(timestamp: event.lastTimestamp) }
    DetailRow("Count", value: event.count.map(String.init))
    DetailRow("Type") {
      Text(event.type ?? "")
        .foregroundStyle(event.isWarning ? AnyShapeStyle(StatusTone.error.text) : AnyShapeStyle(.primary))
    }
    DetailSectionTitle("Involved object")
    Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 6) {
      GridRow {
        Text("Name")
        Text("Namespace")
        Text("Kind")
        Text("Field Path")
      }
      .foregroundStyle(.secondary)
      Divider()
      GridRow {
        ResourceCells.link(
          object?.name ?? "", to: EventsResources.involvedObjectLink(event, context: context), context: context)
        Text(object?.namespace ?? "")
        Text(object?.kind ?? "")
        Text(object?.fieldPath ?? "")
          .textSelection(.enabled)
      }
    }
    .padding(.vertical, 4)
  }
}
