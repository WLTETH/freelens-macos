/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import DesignSystem
import AppKit
import Foundation
import KubeKit
import Observation
import SwiftUI

/// The details of the object of a link (`KubeObjectDetails`): the title "Kind: name", the menu of
/// the object in the toolbar, then its metadata, the sections of its kind and its events. The
/// object comes from the store of its kind, or is fetched when the store does not have it, and
/// stays current with the store.
struct ResourceDetails<T: KubeModel>: View {
  let kind: ResourceKind<T>
  let link: ResourceLink
  let context: ResourceContext

  @State private var model = ResourceDetailsModel<T>()

  var body: some View {
    let object = model.object
    DetailPanel(
      title: object.map { "\($0.kind ?? kind.resource.kind): \($0.name)" } ?? "",
      actions: object.map { kind.menu(for: $0, context: context) } ?? [],
      onClose: { context.hideDetails() }
    ) {
      if let object {
        ResourceMetaSection(object: object, context: context)
        if let details = kind.details {
          details(object, context)
        }
        if kind.showsEvents {
          ResourceEventsSection(object: object, context: context)
        }
      } else if let error = model.error {
        Text("Resource loading has failed: \(Text(error).bold())")
          .frame(maxWidth: .infinity, alignment: .center)
          .padding(.top, 40)
      } else {
        ProgressView()
          .controlSize(.large)
          .frame(maxWidth: .infinity)
          .padding(.top, 40)
          .accessibilityLabel("Loading")
      }
    }
    .task(id: link) {
      await model.run(store: kind.store(in: context.session), link: link)
    }
  }
}

@MainActor
@Observable
final class ResourceDetailsModel<T: KubeModel> {
  private(set) var object: T?
  private(set) var error: String?

  /// Finds the object in the store, or fetches it, then follows the changes of the store.
  func run(store: KubeObjectStore<T>, link: ResourceLink) async {
    let path = link.path
    let byPath = await store.item(path: path)
    let items = await store.snapshot.items
    if let found = byPath ?? Self.find(link, in: items) {
      object = found
    } else {
      do {
        object = try await store.load(name: link.name, namespace: link.namespace)
      } catch {
        if Task.isCancelled { return }
        self.error = ResourceErrors.message(error)
        return
      }
    }
    for await snapshot in await store.updates() {
      if let found = Self.find(link, in: snapshot.items) { object = found }
    }
  }

  static func find(_ link: ResourceLink, in items: [T]) -> T? {
    items.first { $0.name == link.name && $0.namespace == link.namespace }
  }
}

/// The metadata of an object (`KubeObjectMeta`), with the uid, the link and the resource version
/// hidden as in the Electron app.
public struct ResourceMetaSection<T: KubeModel>: View {
  let object: T
  let context: ResourceContext

  public init(object: T, context: ResourceContext) {
    self.object = object
    self.context = context
  }

  private static var lastAppliedAnnotation: String { "kubectl.kubernetes.io/last-applied-configuration" }

  public var body: some View {
    let metadata = object.metadata
    if let created = metadata.creationTimestamp {
      DetailRow("Created") {
        TimelineView(.periodic(from: .now, by: 1)) { timeline in
          Text(
            "\(KubeAge.text(creationTimestamp: created, now: timeline.date, compact: false)) ago (\(ResourceDates.locale(created)))"
          )
        }
      }
    }
    if let deleted = metadata.deletionTimestamp {
      DetailRow("Deleted") { ResourceTimestampText(timestamp: deleted) }
    }
    DetailRow("Name", value: object.name)
    if let namespace = object.namespace {
      DetailRow("Namespace") {
        ResourceCells.link(
          namespace, to: context.link(kind: "Namespace", apiVersion: "v1", name: namespace), context: context)
      }
    }
    DetailLabelsRow("Labels", labels: object.labelStrings)
    DetailLabelsRow("Annotations", labels: object.annotationStrings(filter: true))
    if let applied = metadata.annotations?[Self.lastAppliedAnnotation] {
      DetailRow("Last Applied Configuration") {
        ResourceYAMLToggle(label: Self.lastAppliedAnnotation, text: Self.lastAppliedYAML(applied))
      }
    }
    DetailLabelsRow("Finalizers", labels: object.finalizers)
    if !object.ownerReferences.isEmpty {
      DetailRow("Controlled By") {
        VStack(alignment: .leading, spacing: 2) {
          ForEach(Array(object.ownerReferences.enumerated()), id: \.offset) { _, owner in
            HStack(spacing: 4) {
              Text(owner.kind)
              ResourceCells.link(
                owner.name,
                to: context.link(
                  kind: owner.kind, apiVersion: owner.apiVersion, name: owner.name, parentNamespace: object.namespace),
                context: context)
            }
          }
        }
      }
    }
    if let managedFields = metadata.managedFields, !managedFields.isEmpty {
      DetailRow("Managed Fields") {
        VStack(alignment: .leading, spacing: 0) {
          ForEach(Array(metadata.managedFieldsEntries.enumerated()), id: \.offset) { _, entry in
            ResourceYAMLToggle(
              label: Self.managedFieldsLabel(entry),
              tooltip: entry.time.map { ResourceTimestampText.text($0, now: .now) },
              text: Self.managedFieldsYAML(entry))
          }
        }
      }
    }
  }

  /// `ManagedFieldEntryLabel`: "manager: operation", and the subresource in parentheses.
  static func managedFieldsLabel(_ entry: KubeManagedFieldsEntry) -> String {
    let subresource = entry.subresource.flatMap { $0.isEmpty ? nil : " (\($0))" } ?? ""
    return "\(entry.manager): \(entry.operation)\(subresource)"
  }

  /// The fields of an entry as YAML; nothing when it has none, as `yaml.dump(undefined)`.
  static func managedFieldsYAML(_ entry: KubeManagedFieldsEntry) -> String {
    entry.fieldsV1.map(KubeYAML.dump) ?? ""
  }

  /// `formatLastAppliedConfiguration`: `kubectl apply` stores the manifest as JSON, which shows as
  /// YAML, like the rest of the resource. A value that is not JSON shows as it is.
  static func lastAppliedYAML(_ value: String) -> String {
    KubeYAML.dump(json: value) ?? value
  }
}

/// A label with a "Show" / "Hide" toggle that opens a YAML text below it (`DrawerParamToggler`
/// around a read-only `CopyableMonacoEditor` of height 200): monospaced, selectable, scrolling,
/// with a button that copies it.
struct ResourceYAMLToggle: View {
  let label: String
  var tooltip: String?
  let text: String
  @State private var isExpanded = false
  @State private var didCopy = false

  var body: some View {
    VStack(alignment: .leading, spacing: 4) {
      HStack(spacing: 8) {
        Text(label)
          .foregroundStyle(.secondary)
          .help(tooltip ?? "")
        Button {
          isExpanded.toggle()
        } label: {
          HStack(spacing: 2) {
            Text(isExpanded ? "Hide" : "Show")
            Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
              .imageScale(.small)
          }
        }
        .buttonStyle(.link)
        .accessibilityLabel(label)
        .accessibilityValue(isExpanded ? "Shown" : "Hidden")
      }
      if isExpanded {
        ZStack(alignment: .topTrailing) {
          ScrollView([.vertical, .horizontal]) {
            Text(text)
              .font(.system(.callout, design: .monospaced))
              .textSelection(.enabled)
              .frame(maxWidth: .infinity, alignment: .leading)
              .padding(6)
          }
          .frame(height: 200)
          .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 4))
          Button {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
            didCopy = true
          } label: {
            Image(systemName: didCopy ? "checkmark" : "doc.on.doc")
          }
          .buttonStyle(.borderless)
          .help("Copy")
          .accessibilityLabel("Copy")
          .padding(6)
        }
      }
    }
    .padding(.vertical, 8)
  }
}

/// The events of an object at the end of its details (`KubeEventDetails`), the latest first. It
/// keeps the event store current while it shows.
public struct ResourceEventsSection<T: KubeModel>: View {
  let object: T
  let context: ResourceContext
  @State private var events: [KubeEvent] = []

  public init(object: T, context: ResourceContext) {
    self.object = object
    self.context = context
  }

  public var body: some View {
    DetailSectionTitle("Events")
    Group {
      if events.isEmpty {
        Text("No events found")
          .foregroundStyle(.secondary)
          .padding(.vertical, 8)
      } else {
        ForEach(events, id: \.id) { event in
          VStack(alignment: .leading, spacing: 0) {
            Text(event.message ?? "")
              .fontWeight(.semibold)
              .foregroundStyle(event.isWarning ? AnyShapeStyle(StatusTone.error.text) : AnyShapeStyle(.primary))
              .textSelection(.enabled)
              .padding(.vertical, 6)
            DetailRow("Source", value: event.sourceText)
            DetailRow("Count", value: String(event.totalCount))
            DetailRow("Sub-object", value: event.involvedObject?.fieldPath)
            if let last = event.lastTimestamp {
              DetailRow("Last seen") { ResourceTimestampText(timestamp: last) }
            }
          }
          .padding(.bottom, 8)
        }
      }
    }
    .task(id: object.id) {
      let session = context.session
      let watch = session.stores.watch(session.events)
      defer { watch.cancel() }
      for await snapshot in await session.events.updates() {
        events = ResourceEventsSection.events(of: object, in: snapshot.items)
      }
    }
  }

  /// `getEventsByObject` then `sortEvents`: the events whose object has the uid of `object`, or for a
  /// node its name, ordered by the last time they were seen, the latest first.
  static func events(of object: T, in events: [KubeEvent]) -> [KubeEvent] {
    let isNode = object.kind == "Node"
    let id = isNode ? object.name : object.id
    let matching = events.filter { event in
      event.involvedObject?.uid == id && (!isNode || event.involvedObject?.kind == "Node")
    }
    return matching.enumerated().sorted { left, right in
      let leftTime = ResourceDates.unixSeconds(left.element.lastTimestamp)
      let rightTime = ResourceDates.unixSeconds(right.element.lastTimestamp)
      return leftTime == rightTime ? left.offset < right.offset : leftTime > rightTime
    }.map(\.element)
  }
}

/// A time as "5m ago (date)", which keeps counting, or `<unknown>` (`DurationAbsoluteTimestamp`).
public struct ResourceTimestampText: View {
  let timestamp: String?

  public init(timestamp: String?) {
    self.timestamp = timestamp
  }

  public var body: some View {
    if let timestamp, ResourceTime.parse(timestamp) != nil {
      TimelineView(.periodic(from: .now, by: 1)) { timeline in
        Text(Self.text(timestamp, now: timeline.date))
      }
    } else {
      Text(Self.text(timestamp, now: .now))
    }
  }

  /// The text the view shows at `now`.
  static func text(_ timestamp: String?, now: Date) -> String {
    guard let timestamp, ResourceTime.parse(timestamp) != nil else { return "<unknown>" }
    return "\(KubeAge.text(creationTimestamp: timestamp, now: now)) ago (\(ResourceDates.locale(timestamp)))"
  }
}

enum ResourceDates {
  /// A time in the time zone and the format of the system (`LocaleDate`).
  static func locale(_ timestamp: String) -> String {
    guard let date = ResourceTime.parse(timestamp) else { return timestamp }
    return date.formatted(date: .abbreviated, time: .standard)
  }

  /// `timeToUnix`: the whole seconds of a time, 0 when it is missing or does not parse.
  static func unixSeconds(_ timestamp: String?) -> Int {
    guard let date = timestamp.flatMap(ResourceTime.parse) else { return 0 }
    return Int((date.timeIntervalSince1970).rounded(.down))
  }
}
