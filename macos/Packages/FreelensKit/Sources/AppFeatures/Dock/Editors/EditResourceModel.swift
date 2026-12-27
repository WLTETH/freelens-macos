/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation
import KubeKit
import Observation
import SidecarClient

/// The requests of the editors to a cluster, with the raw text of the objects, so that no field the
/// app does not know is lost.
struct RawResources {
  var client: @MainActor () -> KubeClient?

  private func connected() async throws -> KubeClient {
    guard let client = await client() else { throw EditorFailure("The cluster is not connected") }
    return client
  }

  private static func fullPath(_ selfLink: String) -> String { KubeClient.apiBase + selfLink }

  func get(_ selfLink: String) async throws -> KubeOrderedValue {
    let data = try await connected().send(KubeRequest(path: Self.fullPath(selfLink)))
    return try OrderedJSON.parse(data)
  }

  func patch(_ selfLink: String, body: String, strategy: KubePatchStrategy) async throws -> KubeOrderedValue {
    let data = try await connected().send(
      KubeRequest(
        method: "PATCH", path: Self.fullPath(selfLink), headers: ["Content-Type": strategy.header],
        body: Data(body.utf8)))
    return try OrderedJSON.parse(data)
  }

  /// `requestKubeObjectCreation`: main applies the YAML with kubectl (`/api/stack` of the proxy),
  /// and answers with the object it made.
  func apply(_ yaml: String) async throws -> KubeOrderedValue {
    let data = try await connected().send(
      KubeRequest(
        method: "POST", path: "/api/stack", headers: ["Content-Type": "application/json"],
        body: Data(KubeOrderedValue.string(yaml).json.utf8)))
    let result = try OrderedJSON.parse(data)
    guard result["callWasSuccessful"] == .bool(true), let text = result["response"]?.stringValue else {
      throw EditorFailure(result["error"]?.stringValue ?? "Unknown error")
    }
    return try OrderedJSON.parse(Data(text.utf8))
  }
}

extension KubePatchStrategy {
  var header: String {
    switch self {
    case .json: "application/json-patch+json"
    case .merge: "application/merge-patch+json"
    case .strategic: "application/strategic-merge-patch+json"
    }
  }
}

struct EditorFailure: Error, LocalizedError {
  var message: String
  init(_ message: String) { self.message = message }
  var errorDescription: String? { message }

  static func describe(_ error: Error) -> String {
    switch error {
    case KubeError.status(let status): status.message.isEmpty ? status.explanation : status.message
    case let error as YAMLError: error.description
    default: error.localizedDescription
    }
  }
}

/// The request that saves an edit (`getPatchRequestFor` and `save` of the Electron app).
struct ResourcePatch: Equatable {
  /// The path of the object, under the API of the cluster; a resize goes to its subresource.
  var path: String
  var strategy: KubePatchStrategy
  var body: String

  static let versionAnnotation = "freelens.app/resource-version"

  /// The path of the object at another version of its API.
  static func path(_ selfLink: String, atVersion version: String) -> String? {
    var parts = selfLink.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
    let index = parts.count > 1 && parts[1] == "api" ? 2 : 3
    guard parts.count > index, parts[0].isEmpty, parts[1] == "api" || parts[1] == "apis" else { return nil }
    parts[index] = version
    return parts.joined(separator: "/")
  }

  private static var podResourcePath: Regex<(Substring, Substring, Substring?, Substring?, Substring?)> {
    /\/spec\/(resources(\/.*)?|(containers|initContainers)\/[0-9]+\/resources(\/.*)?)/
  }

  /// What to send so that `current`, the object of the editor, is saved, given `first`, the object
  /// the editor started with.
  static func make(current: KubeOrderedValue, first: KubeOrderedValue) throws -> ResourcePatch {
    var current = current
    var operations = JSONPatch.diff(first, current)
    if current["kind"]?.stringValue == "Pod",
      operations.contains(where: { $0.path.wholeMatch(of: podResourcePath) != nil })
    {
      guard operations.allSatisfy({ $0.path.wholeMatch(of: podResourcePath) != nil }) else {
        throw EditorFailure(
          "Pod resource updates must be saved separately from other pod changes because Kubernetes uses the resize subresource for requests and limits.")
      }
      let path = try selfLink(of: current)
      return ResourcePatch(path: path + "/resize", strategy: .strategic, body: resizeBody(current).json)
    }
    guard var metadata = current["metadata"], metadata.isObject else {
      throw EditorFailure("The object has no metadata")
    }
    var annotations = metadata["annotations"] ?? .object([])
    if !annotations.isObject { annotations = .object([]) }
    let apiVersion = current["apiVersion"]?.stringValue ?? ""
    annotations.set(versionAnnotation, .string(String(apiVersion.split(separator: "/").last ?? "")))
    metadata.set("annotations", annotations)
    current.set("metadata", metadata)
    operations = JSONPatch.diff(first, current)
    return ResourcePatch(
      path: try selfLink(of: current), strategy: .json,
      body: KubeOrderedValue.array(operations.map(\.ordered)).json)
  }

  /// `getEditSelfLinkFor`.
  static func selfLink(of object: KubeOrderedValue) throws -> String {
    let link = object["metadata"]?["selfLink"]?.stringValue
    var result = link
    if let version = object["metadata"]?["annotations"]?[versionAnnotation]?.stringValue {
      result = link.flatMap { path($0, atVersion: version) }
    }
    guard let result, result.hasPrefix("/") else {
      throw EditorFailure("Cannot save resource, unknown selfLink: \"\(link ?? "")\"")
    }
    return result
  }

  private static func resizeBody(_ pod: KubeOrderedValue) -> KubeOrderedValue {
    let spec = pod["spec"]
    func containers(_ key: String) -> KubeOrderedValue? {
      guard case .array(let items)? = spec?[key] else { return nil }
      return .array(
        items.map { item in
          var members: [KubeOrderedValue.Member] = []
          if let name = item["name"] { members.append(.init("name", name)) }
          if let resources = item["resources"] { members.append(.init("resources", resources)) }
          return .object(members)
        })
    }
    var members: [KubeOrderedValue.Member] = []
    if let resources = spec?["resources"] { members.append(.init("resources", resources)) }
    if let list = containers("containers") { members.append(.init("containers", list)) }
    if let list = containers("initContainers") { members.append(.init("initContainers", list)) }
    return .object([.init("spec", .object(members))])
  }
}

/// An edit tab (`EditResourceModel`). The object is read once, when the tab first shows: a change of
/// the object in the cluster never replaces what the user typed.
@MainActor
@Observable
final class EditResourceModel {
  enum State: Equatable {
    case loading
    case loaded
    case failed(String)
  }

  private(set) var state = State.loading
  /// The path of the object; a save can move it to another version.
  private(set) var selfLink: String
  private(set) var text = ""
  private(set) var errorLine: Int?
  private(set) var error: String?
  private(set) var isSaving = false
  private(set) var sortKeys = false
  private(set) var showsManagedFields = false
  private(set) var kind = ""
  private(set) var name = ""
  private(set) var namespace = ""

  @ObservationIgnored private var draft: String?
  @ObservationIgnored private var firstDraft = ""
  @ObservationIgnored private var resource: KubeOrderedValue = .null
  @ObservationIgnored private var savedManagedFields: KubeOrderedValue?
  @ObservationIgnored private var savedUnsorted: String?
  @ObservationIgnored private let resources: RawResources
  /// Called with the draft that is not saved, `nil` when the editor has no change.
  @ObservationIgnored var onDraft: (String?) -> Void = { _ in }

  init(selfLink: String, draft: String?, resources: RawResources) {
    self.selfLink = selfLink
    self.draft = draft
    self.resources = resources
    text = draft ?? ""
  }

  func load() async {
    guard state != .loaded else { return }
    state = .loading
    do {
      var object = try await read(selfLink)
      if let version = object["metadata"]?["annotations"]?[ResourcePatch.versionAnnotation]?.stringValue {
        guard let path = ResourcePatch.path(selfLink, atVersion: version) else {
          throw EditorFailure("Object's selfLink is invalid: \"\(selfLink)\"")
        }
        object = try await read(path)
      }
      resource = object
      kind = object["kind"]?.stringValue ?? ""
      name = object["metadata"]?["name"]?.stringValue ?? ""
      namespace = object["metadata"]?["namespace"]?.stringValue ?? "default"
      savedManagedFields = object["metadata"]?["managedFields"]
      firstDraft = dump(shown(object), sorted: sortKeys)
      text = draft ?? firstDraft
      validate()
      state = .loaded
    } catch {
      state = .failed("Loading resource failed: \(EditorFailure.describe(error))")
    }
  }

  /// The object at a path, with that path as its `metadata.selfLink`.
  private func read(_ path: String) async throws -> KubeOrderedValue {
    var object = try await resources.get(path)
    guard var metadata = object["metadata"] else { throw EditorFailure("Resource not found") }
    metadata.set("selfLink", .string(path))
    object.set("metadata", metadata)
    return object
  }

  private func shown(_ object: KubeOrderedValue) -> KubeOrderedValue {
    guard !showsManagedFields, var metadata = object["metadata"] else { return object }
    var result = object
    metadata.set("managedFields", nil)
    result.set("metadata", metadata)
    return result
  }

  private func dump(_ value: KubeOrderedValue, sorted: Bool) -> String {
    KubeYAML.dump(ordered: sorted ? value.sortingKeys : value)
  }

  /// The user typed, or a choice rewrote the text.
  func edit(_ value: String) {
    guard state == .loaded, value != text else { return }
    text = value
    draft = value == firstDraft ? nil : value
    onDraft(draft)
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

  var canSave: Bool { state == .loaded && error == nil && !isSaving }

  /// The "Managed Fields" box.
  func setShowsManagedFields(_ value: Bool) {
    savedUnsorted = nil
    showsManagedFields = value
    guard var object = try? YAMLCodec.load(text), var metadata = object["metadata"] else { return }
    if value {
      if let savedManagedFields { metadata.set("managedFields", savedManagedFields) }
    } else if let fields = metadata["managedFields"] {
      savedManagedFields = fields
      metadata.set("managedFields", nil)
    }
    object.set("metadata", metadata)
    // The box alone is no change of the object, so the start moves with the text.
    let untouched = text == firstDraft
    let next = dump(object, sorted: sortKeys)
    if untouched {
      firstDraft = next
      // Sort rebuilds an unedited document from this object, including after a save.
      if var original = resource["metadata"] {
        original.set("managedFields", metadata["managedFields"])
        resource.set("metadata", original)
      }
    }
    edit(next)
  }

  /// The "Sort" box: it rewrites the text of the editor, and keeps what the user typed.
  func setSortKeys(_ value: Bool) {
    sortKeys = value
    let untouched = text == firstDraft
    if untouched {
      let next = value ? dump(shown(resource), sorted: true) : savedUnsorted ?? dump(shown(resource), sorted: false)
      if value { savedUnsorted = text }
      firstDraft = next
      text = next
      return
    }
    guard value, let object = try? YAMLCodec.load(text) else { return }
    edit(dump(object, sorted: true))
  }

  /// Saves the change as a patch. Returns the message of the result, or throws why it was not saved.
  func save() async throws -> (kind: String, name: String) {
    guard canSave else { throw EditorFailure(error ?? "The resource is not loaded") }
    let sent = text
    let current = try YAMLCodec.load(sent)
    let first = try YAMLCodec.load(firstDraft)
    let patch = try ResourcePatch.make(current: current, first: first)
    isSaving = true
    defer { isSaving = false }
    let answer = try await resources.patch(patch.path, body: patch.body, strategy: patch.strategy)
    var saved = current
    if patch.strategy == .json {
      // The annotation was sent, so the next save starts from an object that has it.
      var metadata = saved["metadata"] ?? .object([])
      var annotations = metadata["annotations"] ?? .object([])
      if !annotations.isObject { annotations = .object([]) }
      let apiVersion = saved["apiVersion"]?.stringValue ?? ""
      annotations.set(ResourcePatch.versionAnnotation, .string(String(apiVersion.split(separator: "/").last ?? "")))
      metadata.set("annotations", annotations)
      saved.set("metadata", metadata)
      selfLink = patch.path
    }
    // "Sort" shows the object again from here, so it must not be the one from before the save.
    resource = saved
    savedUnsorted = nil
    firstDraft = dump(saved, sorted: true)
    // What was typed during the request is still a change.
    let changed = (try? YAMLCodec.load(text)).map { $0 != current } ?? true
    draft = changed ? text : nil
    onDraft(draft)
    return (answer["kind"]?.stringValue ?? kind, answer["metadata"]?["name"]?.stringValue ?? name)
  }
}
