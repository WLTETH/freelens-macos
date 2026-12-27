/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import DesignSystem
import Foundation
import KubeKit
import Observation
import SidecarClient
import SwiftUI

/// SwiftUI has its own `Namespace`.
typealias KubeNamespace = KubeKit.Namespace

/// The namespaces of a cluster: the list at `/namespaces` (`NamespacesRoute`), the details of a
/// namespace (`NamespaceDetails`) and the dialog that adds one (`AddNamespaceDialog`). The namespace
/// selector of the toolbar is `AppFeatures/Cluster/Namespaces/`; both read the namespace store of
/// the session.
@MainActor
enum NamespacesResources {
  static let path = "/namespaces"

  static var registrations: [ClusterResourceRegistration] {
    [.list(path, list)]
  }

  /// The ids of the columns, as `columnId` of `route.tsx`.
  enum Column {
    static let name = "name"
    static let labels = "labels"
    static let age = "age"
    static let status = "status"
  }

  /// The CRD of the anchor that the hierarchical namespace controller keeps for a subnamespace, in
  /// its parent.
  static let anchorDefinitionName = "subnamespaceanchors.hnc.x-k8s.io"

  static var kind: ResourceKind<KubeNamespace> {
    ResourceKind(
      KubeNamespace.self,
      details: { namespace, context in AnyView(NamespaceDetailsSection(namespace: namespace, context: context)) },
      didDelete: { namespace, session in session.selection.clearSelected([namespace.name]) },
      removeRow: { namespace, session in try await remove(namespace, session: session) },
      staticItems: { session in accessibleNamespaces(of: session) })
  }

  static var list: ResourceList<KubeNamespace> {
    ResourceList(
      kind: kind, title: "Namespaces", tableId: "namespaces",
      add: ResourceAdd(help: "Add Namespace") { context, close in
        AnyView(AddNamespaceDialog(model: AddNamespaceModel(), context: context, close: close))
      },
      searchFilters: [{ $0.searchFields }, { [$0.phase] }], isConfigurable: true, columns: columns)
  }

  static func columns(_ context: ResourceContext) -> [ResourceColumn<KubeNamespace>] {
    [
      ResourceColumn(
        id: Column.name, title: "Name", minWidth: 120, idealWidth: 240, sortKey: { .text($0.name) }
      ) { namespace in
        HStack(spacing: 6) {
          ResourceCells.text(namespace.name)
          if namespace.isSubnamespace {
            Text("S")
              .font(.caption2.weight(.semibold))
              .padding(.horizontal, 4)
              .background(.quaternary, in: RoundedRectangle(cornerRadius: 3))
              .help("Subnamespace")
              .accessibilityLabel("Subnamespace")
          }
        }
      },
      ResourceColumn(
        id: Column.labels, title: "Labels", minWidth: 120, idealWidth: 320,
        sortKey: { .list($0.labelStrings.map { .text($0) }) }
      ) { namespace in
        ScrollView(.horizontal, showsIndicators: false) {
          HStack(spacing: 4) {
            ForEach(namespace.labelStrings, id: \.self) { Badge($0, size: .small, isFlat: true, isExpandable: false) }
          }
        }
        .help(namespace.labelStrings.joined(separator: ", "))
      },
      .age(id: Column.age),
      ResourceColumn(
        id: Column.status, title: "Status", minWidth: 70, idealWidth: 100, sortKey: { .text($0.phase) }
      ) { namespace in
        ResourceCells.status(namespace.phase, tone: tone(of: namespace.phase))
      },
    ]
  }

  /// `namespaceStatus`: Active is green, Terminating and Finalizing the color of terminated things.
  static func tone(of phase: String) -> StatusTone? {
    switch phase.lowercased() {
    case "active": .ok
    case "terminating", "finalizing": .terminated
    default: nil
    }
  }

  /// `getDummyNamespace`: the namespaces the user limited the cluster to, which the list shows
  /// instead of asking the cluster, as `loadItems` of the namespace store does. `nil` when none.
  static func accessibleNamespaces(of session: ClusterSession) -> [KubeNamespace]? {
    let names = session.selection.accessibleNamespaces
    guard !names.isEmpty else { return nil }
    return names.compactMap { name in
      let metadata: JSONValue = [
        "name": .string(name), "uid": .string(name), "resourceVersion": "",
        "selfLink": .string("/api/v1/namespaces/\(name)"),
      ]
      let object = JSONValue.object(["kind": "Namespace", "apiVersion": "v1", "metadata": metadata])
      return (try? object.serialized()).flatMap { try? JSONDecoder().decode(KubeNamespace.self, from: $0) }
    }
  }

  // MARK: Removing

  /// `requestDeleteNamespace`: a subnamespace first loses its anchor, then every namespace is deleted.
  static func remove(_ namespace: KubeNamespace, session: ClusterSession) async throws {
    let client = session.client
    if namespace.isSubnamespace, let anchor = try await anchorResource(client: client) {
      do {
        try await client.delete(
          KubeNamespace.self, resource: anchor, name: namespace.name, namespace: parent(of: namespace))
      } catch KubeError.status(let status) where status.code == 404 {
        // No anchor: the namespace goes on its own.
      }
    }
    try await ResourceDelete.delete(namespace, resource: KubeNamespace.resource, mode: .delete, client: client)
    session.selection.clearSelected([namespace.name])
  }

  /// The anchor resource at the version of its CRD (`getResourceApiBase`). `nil` when the cluster has
  /// no such CRD, so that there is no anchor to delete.
  static func anchorResource(client: KubeClient) async throws -> KubeResource? {
    do {
      let definition = try await client.get(
        CustomResourceDefinition.self, resource: CustomResourceDefinition.resource, name: anchorDefinitionName)
      return definition.customResource()
    } catch KubeError.status(let status) where status.code == 404 {
      return nil
    }
  }

  /// The namespace that the annotation `hnc.x-k8s.io/subnamespace-of` names.
  static func parent(of namespace: KubeNamespace) -> String? {
    namespace.metadata.annotations?["hnc.x-k8s.io/subnamespace-of"]
  }
}

// MARK: Details

/// The details of a namespace, after its metadata: its status, its quotas and its limit ranges.
struct NamespaceDetailsSection: View {
  let namespace: KubeNamespace
  let context: ResourceContext
  @State private var quotas = WorkloadWatchedObjects<ResourceQuota>()
  @State private var limitRanges = WorkloadWatchedObjects<LimitRange>()

  var body: some View {
    DetailRow("Status") {
      ResourceCells.status(namespace.phase, tone: NamespacesResources.tone(of: namespace.phase))
    }
    let quotaItems = quotas.items.filter { $0.namespace == namespace.name }
    DetailRow("Resource Quotas") {
      if quotaItems.isEmpty && !quotas.isLoaded {
        ProgressView().controlSize(.small).accessibilityLabel("Loading")
      } else {
        links(quotaItems.map { ResourceLink(resource: ResourceQuota.resource, name: $0.name, namespace: $0.namespace) })
      }
    }
    let rangeItems = limitRanges.items.filter { $0.namespace == namespace.name }
    DetailRow("Limit Ranges") {
      if rangeItems.isEmpty && !limitRanges.isLoaded {
        ProgressView().controlSize(.small).accessibilityLabel("Loading")
      } else {
        links(rangeItems.map { ResourceLink(resource: LimitRange.resource, name: $0.name, namespace: $0.namespace) })
      }
    }
    Color.clear.frame(height: 0)
      .task(id: namespace.id) {
        let session = context.session
        async let quota: Void = quotas.run(store: ResourceQuotasResources.kind.store(in: session), session: session)
        async let ranges: Void = limitRanges.run(store: LimitRangesResources.kind.store(in: session), session: session)
        _ = await (quota, ranges)
      }
  }

  private func links(_ links: [ResourceLink]) -> some View {
    HStack(spacing: 8) {
      ForEach(links, id: \.path) { link in
        ResourceCells.link(link.name, to: link, context: context)
      }
    }
  }
}

// MARK: Add dialog

/// The field of the dialog that adds a namespace.
@MainActor
@Observable
final class AddNamespaceModel {
  private(set) var name = ""
  private(set) var isCreating = false

  /// The name is lowercase.
  func setName(_ text: String) {
    name = text.lowercased()
  }

  /// The name without the spaces around it (`trim`).
  var trimmed: String { name.trimmingCharacters(in: .whitespaces) }

  var isValid: Bool { AddSecretModel.isSystemName(trimmed) }

  /// `addNamespace`. Returns whether the dialog can close.
  func create(context: ResourceContext) async -> Bool {
    guard isValid else { return false }
    isCreating = true
    defer { isCreating = false }
    do {
      _ = try await context.session.client.create(
        KubeNamespace.self, resource: KubeNamespace.resource, name: trimmed, namespace: nil, body: Data("{}".utf8))
      return true
    } catch {
      let message = ResourceErrors.message(error)
      context.resources.notifications?.showError(
        message.isEmpty ? "Unknown error occurred while creating the namespace" : message)
      return false
    }
  }
}

struct AddNamespaceDialog: View {
  @State var model: AddNamespaceModel
  let context: ResourceContext
  let close: @MainActor () -> Void

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      Text("Create Namespace")
        .font(.title3.weight(.semibold))
        .padding([.top, .horizontal], 20)
        .padding(.bottom, 8)
      Form {
        TextField(
          "Namespace",
          text: Binding {
            model.name
          } set: {
            model.setName($0)
          }, prompt: Text("Namespace")
        )
        .onSubmit { create() }
        if !model.trimmed.isEmpty, !model.isValid {
          Text(AddSecretModel.systemNameMessage)
            .font(.caption)
            .foregroundStyle(StatusTone.error.text)
        }
      }
      .formStyle(.grouped)
      HStack {
        Spacer()
        Button("Cancel", role: .cancel) { close() }
          .keyboardShortcut(.cancelAction)
        Button {
          create()
        } label: {
          if model.isCreating { ProgressView().controlSize(.small) } else { Text("Create") }
        }
        .keyboardShortcut(.defaultAction)
        .disabled(!model.isValid || model.isCreating)
      }
      .padding(20)
    }
    .frame(minWidth: 420)
  }

  private func create() {
    guard model.isValid, !model.isCreating else { return }
    Task { if await model.create(context: context) { close() } }
  }
}
