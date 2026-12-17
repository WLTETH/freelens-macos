/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation
import KubeKit
import SidecarClient

/// What a role binding and a cluster role binding have in common.
protocol RBACBinding: KubeModel {
  var subjects: [Subject]? { get }
  var roleRef: RoleRef? { get }
}

extension RoleBinding: RBACBinding {}
extension ClusterRoleBinding: RBACBinding {}

/// A subject as a set holds it (`hashSubject`): its kind, name, namespace and API group.
struct SubjectKey: Hashable {
  var kind: String
  var name: String
  var namespace: String?
  var apiGroup: String?

  init(_ subject: Subject) {
    kind = subject.kind
    name = subject.name
    namespace = subject.namespace
    apiGroup = subject.apiGroup
  }
}

/// A service account chosen for a binding.
struct AccountKey: Hashable {
  var name: String
  var namespace: String
}

/// The writes of the dialog and the details of the bindings. A write is a raw JSON document, so that what
/// the cluster holds and the app does not model stays.
enum BindingLogic {
  /// The subjects of a binding that are not in `removed`, in their order (`removeSubjects`).
  static func remaining(_ subjects: [Subject], removing removed: Set<SubjectKey>) -> [Subject] {
    var seen: Set<SubjectKey> = []
    return subjects.filter { subject in
      let key = SubjectKey(subject)
      return !removed.contains(key) && seen.insert(key).inserted
    }
  }

  /// The subjects the dialog sets: the service accounts, then the users, then the groups. A subject that
  /// the binding already has stays as it is, with its API group; a new one has a kind, a name and, for an
  /// account, a namespace.
  static func subjects(
    accounts: [AccountKey], users: [String], groups: [String], existing: [Subject] = []
  ) throws -> [JSONValue] {
    func kept(_ kind: String, _ name: String, _ namespace: String?) -> JSONValue? {
      guard let subject = existing.first(where: { $0.kind == kind && $0.name == name && $0.namespace == namespace })
      else { return nil }
      return try? json(subject)
    }
    var result: [JSONValue] = []
    for account in accounts {
      result.append(
        kept("ServiceAccount", account.name, account.namespace)
          ?? ["name": .string(account.name), "kind": "ServiceAccount", "namespace": .string(account.namespace)])
    }
    for user in users { result.append(kept("User", user, nil) ?? ["name": .string(user), "kind": "User"]) }
    for group in groups { result.append(kept("Group", group, nil) ?? ["name": .string(group), "kind": "Group"]) }
    return result
  }

  static func json(_ subject: Subject) throws -> JSONValue {
    try JSONValue.parse(try JSONEncoder().encode(subject))
  }

  /// `updateSubjects`: a merge patch of the subjects, which replaces the list and leaves the rest of the
  /// binding, its labels and annotations included.
  static func subjectsPatch(_ subjects: [JSONValue]) throws -> Data {
    try JSONValue.object(["subjects": .array(subjects)]).serialized()
  }

  /// The body of a new binding: the subjects and a reference to the role by name and kind.
  static func createBody(subjects: [JSONValue], roleName: String, roleKind: String) throws -> Data {
    try JSONValue.object([
      "subjects": .array(subjects), "roleRef": ["name": .string(roleName), "kind": .string(roleKind)],
    ]).serialized()
  }

  /// The name the dialog suggests: the name of the role, until the user types another one. It follows the
  /// role while the name is empty or still the name of the role chosen before.
  static func suggestedName(current: String, previousRole: String?, newRole: String?) -> String {
    guard let newRole else { return "" }
    return current.isEmpty || current == previousRole ? newRole : current
  }

  /// The users and groups the dialog starts with when it edits a binding, and its accounts.
  static func split(_ subjects: [Subject]) -> (accounts: [AccountKey], users: [String], groups: [String]) {
    var accounts: [AccountKey] = []
    var users: [String] = []
    var groups: [String] = []
    for subject in subjects {
      switch subject.kind {
      case "ServiceAccount": accounts.append(AccountKey(name: subject.name, namespace: subject.namespace ?? ""))
      case "User": users.append(subject.name)
      case "Group": groups.append(subject.name)
      default: break
      }
    }
    return (accounts, users, groups)
  }

  /// The text of an item added to the editable list: names separated by commas, empty ones dropped.
  static func names(from text: String) -> [String] {
    text.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
  }
}
