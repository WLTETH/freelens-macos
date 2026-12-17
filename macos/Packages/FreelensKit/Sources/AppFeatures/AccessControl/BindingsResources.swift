/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import DesignSystem
import Foundation
import KubeKit
import SidecarClient
import SwiftUI

/// The role bindings of a cluster: the list at `/rolebindings` (`RoleBindings`) and the details of a
/// binding (`RoleBindingDetails`).
@MainActor
enum RoleBindingsResources {
  static let path = "/role-bindings"

  static var registrations: [ClusterResourceRegistration] {
    [.list(path, list)]
  }

  enum Column {
    static let name = "name"
    static let namespace = "namespace"
    static let role = "role"
    static let types = "types"
    static let bindings = "bindings"
    static let age = "age"
  }

  static var kind: ResourceKind<RoleBinding> {
    ResourceKind(
      RoleBinding.self,
      details: { binding, context in AnyView(BindingDetailsSection(binding: binding, context: context)) })
  }

  static var list: ResourceList<RoleBinding> {
    ResourceList(
      kind: kind, title: "Role Bindings", tableId: "access_role_bindings",
      add: ResourceAdd(help: "Create new RoleBinding") { context, close in
        AnyView(BindingDialog<RoleBinding>(editing: nil, context: context, close: close))
      },
      searchFilters: [{ $0.searchFields }, { [$0.subjectNames] }], isConfigurable: true, columns: columns)
  }

  static func columns(_ context: ResourceContext) -> [ResourceColumn<RoleBinding>] {
    [
      .text(id: Column.name, title: "Name", minWidth: 120, idealWidth: 240) { $0.name },
      .namespace(context: context),
      ResourceColumn(
        id: Column.role, title: "Role", minWidth: 100, idealWidth: 180, sortKey: { .optional($0.roleRef?.name) }
      ) { binding in
        if let reference = binding.roleRef {
          ResourceCells.link(reference.name, to: BindingDisplay.roleLink(of: binding), context: context)
        }
      },
      .text(id: Column.types, title: "Types", minWidth: 80, idealWidth: 140) { $0.subjectTypes },
      .text(id: Column.bindings, title: "Bindings", minWidth: 120, idealWidth: 240) { $0.subjectNames },
      .age(id: Column.age),
    ]
  }
}

/// The cluster role bindings: the list at `/clusterrolebindings` (`ClusterRoleBindings`) and the details of
/// a binding.
@MainActor
enum ClusterRoleBindingsResources {
  static let path = "/cluster-role-bindings"

  static var registrations: [ClusterResourceRegistration] {
    [.list(path, list)]
  }

  static var kind: ResourceKind<ClusterRoleBinding> {
    ResourceKind(
      ClusterRoleBinding.self,
      details: { binding, context in AnyView(BindingDetailsSection(binding: binding, context: context)) })
  }

  static var list: ResourceList<ClusterRoleBinding> {
    ResourceList(
      kind: kind, title: "Cluster Role Bindings", tableId: "access_cluster_role_bindings",
      add: ResourceAdd(help: "Create new ClusterRoleBinding") { context, close in
        AnyView(BindingDialog<ClusterRoleBinding>(editing: nil, context: context, close: close))
      },
      searchFilters: [{ $0.searchFields }, { [$0.subjectNames] }], isConfigurable: true, columns: columns)
  }

  static func columns(_ context: ResourceContext) -> [ResourceColumn<ClusterRoleBinding>] {
    [
      .text(id: "name", title: "Name", minWidth: 120, idealWidth: 240) { $0.name },
      ResourceColumn(
        id: "cluster-role", title: "Cluster Role", minWidth: 100, idealWidth: 180,
        sortKey: { .optional($0.roleRef?.name) }
      ) { binding in
        if let reference = binding.roleRef {
          ResourceCells.link(reference.name, to: BindingDisplay.roleLink(of: binding), context: context)
        }
      },
      .text(id: "types", title: "Types", minWidth: 80, idealWidth: 140) { $0.subjectTypes },
      .text(id: "bindings", title: "Bindings", minWidth: 120, idealWidth: 240) { $0.subjectNames },
      .age(id: "age"),
    ]
  }
}

enum BindingDisplay {
  /// The link to the role a binding names: a role in the namespace of the binding, or a cluster role.
  /// (The Electron list always links to a role of the namespace, and so cannot reach a cluster role.)
  static func roleLink<B: RBACBinding>(of binding: B) -> ResourceLink? {
    guard let reference = binding.roleRef, !reference.name.isEmpty else { return nil }
    if reference.kind == Role.resource.kind {
      guard let namespace = binding.namespace else { return nil }
      return ResourceLink(resource: Role.resource, name: reference.name, namespace: namespace)
    }
    return ResourceLink(resource: ClusterRole.resource, name: reference.name, namespace: nil)
  }
}

// MARK: Details

/// The reference of a binding and its subjects, which the user adds to, edits and removes
/// (`RoleBindingDetails`, `ClusterRoleBindingDetails`).
struct BindingDetailsSection<B: RBACBinding>: View {
  let binding: B
  let context: ResourceContext
  @State private var selected: Set<SubjectKey> = []
  @State private var isEditing = false

  private var subjects: [Subject] { binding.subjects ?? [] }

  /// The selected subjects that the binding still has.
  private var selectedSubjects: Set<SubjectKey> { selected.intersection(Set(subjects.map(SubjectKey.init))) }

  var body: some View {
    let reference = binding.roleRef
    DetailSectionTitle("Reference")
    Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 6) {
      GridRow {
        Text("Kind")
        Text("Name")
        Text("API Group")
      }
      .foregroundStyle(.secondary)
      Divider()
      GridRow {
        Text(reference?.kind ?? "")
        ResourceCells.link(reference?.name ?? "", to: BindingDisplay.roleLink(of: binding), context: context)
        Text(reference?.apiGroup ?? "")
      }
      .textSelection(.enabled)
    }
    .padding(.vertical, 4)

    DetailSectionTitle("Bindings")
    if !subjects.isEmpty {
      Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 6) {
        GridRow {
          Color.clear.frame(width: 18, height: 1)
          Text("Type")
          Text("Name")
          Text("Namespace")
        }
        .foregroundStyle(.secondary)
        Divider()
        ForEach(Array(subjects.enumerated()), id: \.offset) { _, subject in
          let key = SubjectKey(subject)
          GridRow {
            Toggle(
              "Select \(subject.name)",
              isOn: Binding {
                selected.contains(key)
              } set: { isOn in
                if isOn { selected.insert(key) } else { selected.remove(key) }
              }
            )
            .labelsHidden()
            Text(subject.kind)
            if subject.kind == "ServiceAccount" {
              ResourceCells.link(
                subject.name,
                to: subject.namespace.map {
                  ResourceLink(resource: ServiceAccount.resource, name: subject.name, namespace: $0)
                }, context: context)
            } else {
              Text(subject.name)
            }
            if let namespace = subject.namespace, !namespace.isEmpty {
              ResourceCells.link(
                namespace, to: ResourceLink(resource: Namespace.resource, name: namespace, namespace: nil),
                context: context)
            } else {
              Text("")
            }
          }
          .contentShape(Rectangle())
          .onTapGesture {
            if selected.contains(key) { selected.remove(key) } else { selected.insert(key) }
          }
        }
      }
      .padding(.vertical, 4)
    }

    HStack {
      Spacer()
      Button {
        isEditing = true
      } label: {
        Label(
          B.resource.isNamespaced ? "Edit bindings" : "Add bindings", systemImage: B.resource.isNamespaced ? "pencil" : "plus")
      }
      .help(
        B.resource.isNamespaced
          ? "Edit bindings of \(reference?.name ?? "")" : "Add bindings to \(reference?.name ?? "")")
      if !selectedSubjects.isEmpty {
        Button(role: .destructive) {
          askToRemove()
        } label: {
          Label("Remove", systemImage: "minus")
        }
        .help("Remove selected bindings from \(reference?.name ?? "")")
      }
    }
    .sheet(isPresented: $isEditing) {
      BindingDialog<B>(editing: binding, context: context) { isEditing = false }
    }
  }

  private func askToRemove() {
    let removed = selectedSubjects
    let binding = binding
    let context = context
    context.confirm.open(
      ConfirmRequest(
        message: WorkloadMenus.message("Remove selected bindings for ", binding.name), labelOk: "Remove",
        ok: {
          let remaining = BindingLogic.remaining(binding.subjects ?? [], removing: removed)
          try await BindingWrites.updateSubjects(
            binding, subjects: try remaining.map { try BindingLogic.json($0) }, context: context)
          selected = []
        }))
  }
}

/// The writes of the bindings.
enum BindingWrites {
  /// `updateSubjects`, through the store, which puts the answer in.
  @MainActor
  @discardableResult
  static func updateSubjects<B: RBACBinding>(_ binding: B, subjects: [JSONValue], context: ResourceContext) async throws
    -> B
  {
    let store = context.session.stores.store(of: B.self)
    return try await store.patch(binding, body: BindingLogic.subjectsPatch(subjects), strategy: .merge)
  }
}
