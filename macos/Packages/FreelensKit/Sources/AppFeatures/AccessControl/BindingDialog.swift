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

/// A role or a cluster role that a binding can name.
struct RoleChoice: Hashable, Identifiable {
  var kind: String
  var name: String
  var namespace: String?

  var id: String { "\(kind)/\(namespace ?? "")/\(name)" }
}

/// The fields of the dialog that creates a binding, or edits the subjects of one
/// (`RoleBindingDialog`, `ClusterRoleBindingDialog`).
@MainActor
@Observable
final class BindingDialogModel<B: RBACBinding> {
  let editing: B?
  var namespace = "default"
  var role: RoleChoice?
  private(set) var name = ""
  private(set) var users: [String] = []
  private(set) var groups: [String] = []
  var accounts: [AccountKey] = []
  var userInput = ""
  var groupInput = ""
  private(set) var isSaving = false

  let roles = WorkloadWatchedObjects<Role>()
  let clusterRoles = WorkloadWatchedObjects<ClusterRole>()
  let serviceAccounts = WorkloadWatchedObjects<ServiceAccount>()

  var isNamespaced: Bool { B.resource.isNamespaced }
  var isEditing: Bool { editing != nil }

  init(editing: B?) {
    self.editing = editing
    reset()
  }

  /// `onOpen` and `reset`: the fields of the binding that is edited, or empty ones.
  func reset() {
    userInput = ""
    groupInput = ""
    guard let binding = editing else {
      namespace = "default"
      role = nil
      name = ""
      users = []
      groups = []
      accounts = []
      return
    }
    name = binding.name
    namespace = binding.namespace ?? ""
    let reference = binding.roleRef
    role = reference.map {
      RoleChoice(kind: $0.kind, name: $0.name, namespace: $0.kind == Role.resource.kind ? binding.namespace : nil)
    }
    let parts = BindingLogic.split(binding.subjects ?? [])
    users = parts.users
    groups = parts.groups
    accounts = parts.accounts
  }

  // MARK: Options

  /// The roles of the namespace of the binding, then the cluster roles.
  var roleOptions: [RoleChoice] {
    let own =
      isNamespaced
      ? roles.items.filter { $0.namespace == namespace }.map {
        RoleChoice(kind: Role.resource.kind, name: $0.name, namespace: $0.namespace)
      } : []
    let cluster = clusterRoles.items.map { RoleChoice(kind: ClusterRole.resource.kind, name: $0.name, namespace: nil) }
    return own + cluster
  }

  /// The service accounts to choose from, and the ones the binding has already, whether they are loaded or not.
  var accountOptions: [AccountKey] {
    var options = serviceAccounts.items.map { AccountKey(name: $0.name, namespace: $0.namespace ?? "") }
    for account in accounts where !options.contains(account) { options.append(account) }
    return options
  }

  // MARK: Fields

  func setName(_ text: String) { name = text }

  /// Picks the role; the name follows it while it is still the name of the role chosen before.
  func choose(_ choice: RoleChoice?) {
    name = BindingLogic.suggestedName(current: name, previousRole: role?.name, newRole: choice?.name)
    role = choice
  }

  func addUsers() {
    for user in BindingLogic.names(from: userInput) where !users.contains(user) { users.append(user) }
    userInput = ""
  }

  func addGroups() {
    for group in BindingLogic.names(from: groupInput) where !groups.contains(group) { groups.append(group) }
    groupInput = ""
  }

  func removeUser(_ user: String) { users.removeAll { $0 == user } }
  func removeGroup(_ group: String) { groups.removeAll { $0 == group } }

  func toggle(_ account: AccountKey) {
    if accounts.contains(account) { accounts.removeAll { $0 == account } } else { accounts.append(account) }
  }

  var hasSubjects: Bool { !accounts.isEmpty || !users.isEmpty || !groups.isEmpty }

  /// The role and the subjects are set, and the name and the namespace for a new binding.
  var canSave: Bool {
    guard hasSubjects, role != nil || isEditing else { return false }
    return isEditing || (!name.isEmpty && (!isNamespaced || !namespace.isEmpty))
  }

  // MARK: Save

  /// `createBindings`: creates the binding, or sets the subjects of the one that is edited. Returns whether the
  /// dialog can close.
  func save(context: ResourceContext) async -> Bool {
    isSaving = true
    defer { isSaving = false }
    do {
      let subjects = try BindingLogic.subjects(
        accounts: accounts, users: users, groups: groups, existing: editing?.subjects ?? [])
      let saved: B
      if let editing {
        saved = try await BindingWrites.updateSubjects(editing, subjects: subjects, context: context)
      } else {
        guard let role else { return false }
        saved = try await context.session.client.create(
          B.self, resource: B.resource, name: name, namespace: isNamespaced ? namespace : nil,
          body: BindingLogic.createBody(subjects: subjects, roleName: role.name, roleKind: role.kind))
      }
      context.showDetails(
        saved.selfLink ?? B.resource.selfLink(name: saved.name, namespace: isNamespaced ? saved.namespace : nil))
      return true
    } catch {
      let message = ResourceErrors.message(error)
      let kind = isNamespaced ? "role bindings" : "ClusterRoleBinding"
      let action = isNamespaced ? (isEditing ? "editing" : "creating") : (isEditing ? "editing the" : "creating a")
      context.resources.notifications?.showError(
        message.isEmpty ? "Unknown error occurred while \(action) \(kind)\(isNamespaced ? "." : "")" : message)
      return false
    }
  }
}

/// The dialog of a binding: Create, or Update for a binding that is edited.
struct BindingDialog<B: RBACBinding>: View {
  let context: ResourceContext
  let close: @MainActor () -> Void
  @State private var model: BindingDialogModel<B>

  init(editing: B?, context: ResourceContext, close: @escaping @MainActor () -> Void) {
    self.context = context
    self.close = close
    _model = State(initialValue: BindingDialogModel(editing: editing))
  }

  var body: some View {
    AccessDialogFrame(
      title: "\(model.isEditing ? "Edit" : "Add") \(B.resource.kind)", actionTitle: model.isEditing ? "Update" : "Create",
      canSubmit: model.canSave, isWorking: model.isSaving,
      submit: { if await model.save(context: context) { close() } }, close: close
    ) {
      if model.isNamespaced {
        Picker("Namespace", selection: $model.namespace) {
          ForEach(accessNamespaceNames(context, including: model.namespace), id: \.self) { Text($0).tag($0) }
        }
        .disabled(model.isEditing)
      }
      Picker(
        model.isNamespaced ? "Role Reference" : "Cluster Role Reference",
        selection: Binding {
          model.role
        } set: {
          model.choose($0)
        }
      ) {
        Text(model.isNamespaced ? "Select role or cluster role ..." : "Select cluster role ...")
          .tag(RoleChoice?.none)
        if let role = model.role, !model.roleOptions.contains(role) {
          Text(role.name).tag(RoleChoice?.some(role))
        }
        ForEach(model.roleOptions) { option in
          Label(option.name, systemImage: option.kind == Role.resource.kind ? "person" : "person.2")
            .help(option.kind)
            .tag(RoleChoice?.some(option))
        }
      }
      .disabled(model.isEditing)
      TextField(
        "Binding Name",
        text: Binding {
          model.name
        } set: {
          model.setName($0)
        }, prompt: Text(model.isNamespaced ? "" : "Name of ClusterRoleBinding ...")
      )
      .disabled(model.isEditing)

      Section("Binding targets") {
        namesEditor(
          title: "Users", prompt: "Bind to User Accounts (comma-separated) ...", input: $model.userInput,
          items: model.users, add: model.addUsers, remove: model.removeUser)
        namesEditor(
          title: "Groups", prompt: "Bind to User Groups (comma-separated) ...", input: $model.groupInput,
          items: model.groups, add: model.addGroups, remove: model.removeGroup)
        VStack(alignment: .leading, spacing: 4) {
          Text("Service Accounts")
            .font(.headline)
          ScrollView {
            VStack(alignment: .leading, spacing: 2) {
              ForEach(model.accountOptions, id: \.self) { account in
                Toggle(
                  "\(account.name) (\(account.namespace))",
                  isOn: Binding {
                    model.accounts.contains(account)
                  } set: { _ in
                    model.toggle(account)
                  })
              }
              if model.accountOptions.isEmpty {
                Text("No service accounts")
                  .foregroundStyle(.secondary)
              }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
          }
          .frame(maxHeight: 200)
        }
      }
    }
    .frame(minHeight: 460)
    .task {
      let session = context.session
      async let roles: Void = model.roles.run(store: session.stores.store(of: Role.self), session: session)
      async let clusterRoles: Void = model.clusterRoles.run(
        store: session.stores.store(of: ClusterRole.self), session: session)
      async let accounts: Void = model.serviceAccounts.run(
        store: session.stores.store(of: ServiceAccount.self), session: session)
      _ = await (roles, clusterRoles, accounts)
    }
  }

  private func namesEditor(
    title: String, prompt: String, input: Binding<String>, items: [String], add: @escaping () -> Void,
    remove: @escaping (String) -> Void
  ) -> some View {
    VStack(alignment: .leading, spacing: 4) {
      Text(title)
        .font(.headline)
      TextField(title, text: input, prompt: Text(prompt))
        .labelsHidden()
        .onSubmit(add)
      ForEach(items, id: \.self) { item in
        HStack {
          Text(item)
          Spacer()
          Button {
            remove(item)
          } label: {
            Image(systemName: "minus.circle")
          }
          .buttonStyle(.borderless)
          .accessibilityLabel("Remove \(item)")
        }
      }
    }
  }
}
