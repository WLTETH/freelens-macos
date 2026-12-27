/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation
import KubeKit
import Observation

/// A "Create resource" tab: a YAML text of one or more objects, which main applies.
@MainActor
@Observable
final class CreateResourceModel {
  struct Created: Equatable {
    var kind: String
    var apiVersion: String
    var name: String
    var namespace: String?
  }

  private(set) var text = ""
  private(set) var error: String?
  private(set) var errorLine: Int?
  private(set) var isCreating = false
  @ObservationIgnored private var isEdited = false
  @ObservationIgnored private let resources: RawResources
  @ObservationIgnored var onText: (String) -> Void = { _ in }

  init(resources: RawResources) {
    self.resources = resources
  }

  /// The stored text of the tab, unless the user typed before it arrived.
  func restore(_ value: String) {
    guard !isEdited else { return }
    text = value
    validate()
  }

  func edit(_ value: String) {
    guard value != text else { return }
    isEdited = true
    text = value
    onText(value)
    validate()
  }

  private func validate() {
    do {
      _ = try YAMLCodec.loadAll(text)
      error = nil
      errorLine = nil
    } catch let failure {
      error = failure.description
      errorLine = failure.line
    }
  }

  var canCreate: Bool {
    error == nil && !isCreating && !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
  }

  /// Creates every object of the text, all at once, and empty documents not at all. `created` and
  /// `failed` run for each. Returns true when there was something to create and all of it was.
  func create(
    created: @escaping @MainActor (Created) -> Void, failed: @escaping @MainActor (String) -> Void
  ) async -> Bool {
    guard canCreate, let documents = try? YAMLCodec.loadAll(text) else { return false }
    let objects = documents.filter { $0.isObject }
    guard !objects.isEmpty else { return false }
    isCreating = true
    defer { isCreating = false }
    let resources = resources
    let requests = objects.map { object in
      let yaml = KubeYAML.dump(ordered: object)
      return Task { @MainActor in
        do {
          let result = try await resources.apply(yaml)
          created(
            Created(
              kind: result["kind"]?.stringValue ?? "", apiVersion: result["apiVersion"]?.stringValue ?? "",
              name: result["metadata"]?["name"]?.stringValue ?? "",
              namespace: result["metadata"]?["namespace"]?.stringValue))
          return true
        } catch {
          failed(EditorFailure.describe(error))
          return false
        }
      }
    }
    var all = true
    for request in requests where await !request.value { all = false }
    return all
  }
}
