/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation
import KubeKit
import SidecarClient
import Yams

/// `DebugContainerSpec`: the debug container that main creates with `kubectl debug`.
struct DebugContainerSpec: Equatable, Sendable {
  var namespace: String
  var pod: String
  var podUid: String
  var container: String
  var image: String
  var target: String
  /// `nil` leaves the profile to kubectl.
  var profile: String?
  /// `NAME=value` items.
  var env: [String] = []
  var custom: String?

  /// What the terminal tab keeps.
  var stored: JSONValue {
    var members: [String: JSONValue] = [
      "namespace": .string(namespace), "pod": .string(pod), "podUid": .string(podUid),
      "container": .string(container), "image": .string(image), "target": .string(target),
    ]
    if let profile { members["profile"] = .string(profile) }
    if !env.isEmpty { members["env"] = .array(env.map { .string($0) }) }
    if let custom { members["custom"] = .string(custom) }
    return .object(members)
  }
}

/// The rules of the debug dialog (`debug-container.ts` and `dialog-state.ts`).
enum PodDebug {
  static let profiles = ["general", "baseline", "restricted", "netadmin", "sysadmin", "legacy"]
  static let defaultImage = "docker.io/library/alpine"
  static let initialEnv = "# NAME: value\n"
  static let initialCustom = [
    "# A partial container spec that kubectl merges into the debug container, for example:",
    "# command: [sleep, infinity]",
    "# securityContext:",
    "#   runAsUser: 0",
    "",
  ].joined(separator: "\n")

  static func unavailableReason(_ pod: Pod) -> String? {
    if pod.metadata.deletionTimestamp != nil || ["Succeeded", "Failed"].contains(pod.status?.phase ?? "") {
      return "This pod is terminating or has finished."
    }
    if pod.metadata.annotations?["kubernetes.io/config.mirror"]?.isEmpty == false {
      return "Static pods do not support ephemeral containers."
    }
    if pod.nodeName?.isEmpty != false { return "The pod must be scheduled on a node before debugging." }
    if pod.spec?.os?["name"]?.stringValue == "windows" || pod.selectedNodeOs == "windows" {
      return "Debug containers currently support Linux pods only."
    }
    return nil
  }

  static func specError(_ spec: DebugContainerSpec) -> String? {
    func isName(_ value: String) -> Bool { value.wholeMatch(of: /[a-z0-9]([-a-z0-9.]*[a-z0-9])?/) != nil }
    func isContainerName(_ value: String) -> Bool {
      value.wholeMatch(of: /[a-z0-9]([-a-z0-9]{0,61}[a-z0-9])?/) != nil
    }
    if !isName(spec.namespace) { return "Invalid namespace." }
    if !isName(spec.pod) { return "Invalid pod name." }
    if spec.podUid.isEmpty { return "Missing pod UID." }
    if !isContainerName(spec.container) { return "Invalid debug container name." }
    if spec.image.utf16.count > 1024 || spec.image.wholeMatch(of: /[^\s\-]\S*/) == nil {
      return "Enter an image reference without spaces."
    }
    if !isContainerName(spec.target) { return "Select a target container." }
    if let profile = spec.profile, !profiles.contains(profile) { return "Invalid profile." }
    if let env = spec.env.first(where: { $0.prefixMatch(of: /[\-._a-zA-Z][\-._a-zA-Z0-9]*=/) == nil }) {
      return "Invalid environment variable: \(env)"
    }
    if (spec.custom?.utf16.count ?? 0) > 64 * 1024 { return "The custom container spec is too long." }
    return nil
  }

  struct Invalid: Error, Equatable {
    var message: String
  }

  /// The `NAME=value` items of the YAML mapping of the environment field.
  static func environment(_ text: String) throws(Invalid) -> [String] {
    try mapping(text, what: "environment").map { key, value in
      let name = key.string ?? json(key)
      switch scalar(value) {
      case .text(let string): return "\(name)=\(string)"
      case .literal("null") where value.scalar != nil: return "\(name)="
      default: return "\(name)=\(json(value))"
      }
    }
  }

  /// The custom spec as written, or `nil` when it holds only comments. Main gives the text to kubectl.
  static func customSpec(_ text: String) throws(Invalid) -> String? {
    try mapping(text, what: "custom container spec", keepsEmpty: true).isEmpty ? nil : text
  }

  /// The members of a text that is one YAML mapping. No document, and a `null` one, have none. With
  /// `keepsEmpty`, an empty mapping answers one placeholder member, as it still counts as a value.
  private static func mapping(
    _ text: String, what: String, keepsEmpty: Bool = false
  ) throws(Invalid) -> [(Yams.Node, Yams.Node)] {
    var documents: [Yams.Node] = []
    do {
      let parser = try Parser(yaml: text, resolver: .basic)
      while let node = try parser.nextRoot() { documents.append(node) }
    } catch {
      let first = "\(error)".split(separator: "\n").first.map(String.init) ?? ""
      throw Invalid(message: "The \(what) is not valid YAML: \(first)")
    }
    if documents.count > 1 { throw Invalid(message: "The \(what) must be a single document.") }
    guard let document = documents.first else { return [] }
    if case .mapping(let members) = document {
      let pairs = members.map { ($0.key, $0.value) }
      return pairs.isEmpty && keepsEmpty ? [(document, document)] : pairs
    }
    if document.scalar != nil, case .literal("null") = scalar(document) { return [] }
    throw Invalid(message: "The \(what) must be a mapping.")
  }

  private enum Scalar {
    case text(String)
    /// The JSON of a value that is not a string.
    case literal(String)
  }

  /// A scalar by the core schema of YAML 1.2, which js-yaml reads with.
  private static func scalar(_ node: Yams.Node) -> Scalar {
    guard case .scalar(let scalar) = node else { return .literal("") }
    let text = scalar.string
    let tag = scalar.tag.description
    if tag == "tag:yaml.org,2002:str" || !(scalar.style == .plain || scalar.style == .any) { return .text(text) }
    switch text {
    case "", "~", "null", "Null", "NULL": return .literal("null")
    case "true", "True", "TRUE": return .literal("true")
    case "false", "False", "FALSE": return .literal("false")
    case ".inf", ".Inf", ".INF", "+.inf", "-.inf", "-.Inf", "-.INF", ".nan", ".NaN", ".NAN": return .literal("null")
    default: break
    }
    var number: Double?
    if text.wholeMatch(of: /0x[0-9a-fA-F]+/) != nil {
      number = UInt64(text.dropFirst(2), radix: 16).map { Double($0) }
    } else if text.wholeMatch(of: /0o[0-7]+/) != nil {
      number = UInt64(text.dropFirst(2), radix: 8).map { Double($0) }
    } else if text.wholeMatch(of: /[\-+]?(\.[0-9]+|[0-9]+(\.[0-9]*)?)([eE][\-+]?[0-9]+)?/) != nil {
      number = Double(text.hasSuffix(".") ? String(text.dropLast()) : text.replacingOccurrences(of: ".e", with: ".0e"))
    }
    guard let number, number.isFinite else { return .text(text) }
    if number.rounded() == number, abs(number) < 1e21 { return .literal(String(format: "%.0f", number)) }
    return .literal("\(number)")
  }

  /// `JSON.stringify`, with the keys in the order of the text.
  private static func json(_ node: Yams.Node) -> String {
    switch node {
    case .mapping(let members):
      return "{" + members.map { "\(quoted($0.key.string ?? json($0.key))):\(json($0.value))" }.joined(separator: ",") + "}"
    case .sequence(let items):
      return "[" + items.map(json).joined(separator: ",") + "]"
    case .scalar:
      switch scalar(node) {
      case .text(let string): return quoted(string)
      case .literal(let literal): return literal
      }
    case .alias: return "null"
    }
  }

  private static func quoted(_ text: String) -> String {
    let encoder = JSONEncoder()
    encoder.outputFormatting = .withoutEscapingSlashes
    return (try? encoder.encode(text)).map { String(decoding: $0, as: UTF8.self) } ?? "\"\""
  }
}
