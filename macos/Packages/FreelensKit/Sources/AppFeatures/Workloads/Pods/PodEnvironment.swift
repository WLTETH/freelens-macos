/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import DesignSystem
import Foundation
import KubeKit
import SidecarClient
import SwiftUI

/// What the Environment row of a container shows (`ContainerEnvironment`): the variables ordered by
/// name, then those of `envFrom`. Pure, so that tests need no cluster.
enum PodEnvironment {
  /// A config map or secret the environment names, which the view loads.
  struct Reference: Hashable {
    var kind: String
    var name: String
  }

  /// The value of a variable: text, or a secret the user reveals.
  enum Value: Equatable {
    case text(String)
    case secret(name: String, key: String)
  }

  struct Variable: Equatable {
    var name: String
    var value: Value
  }

  /// The config maps and secrets the container reads.
  static func references(of container: Container) -> Set<Reference> {
    var references: Set<Reference> = []
    for variable in container.env ?? [] {
      if let name = variable.valueFrom?["configMapKeyRef"]?["name"]?.stringValue, !name.isEmpty {
        references.insert(Reference(kind: "ConfigMap", name: name))
      }
    }
    for source in container.envFrom ?? [] {
      if let name = source["secretRef"]?["name"]?.stringValue, !name.isEmpty {
        references.insert(Reference(kind: "Secret", name: name))
      }
      if let name = source["configMapRef"]?["name"]?.stringValue, !name.isEmpty {
        references.insert(Reference(kind: "ConfigMap", name: name))
      }
    }
    return references
  }

  /// The variables of `env`, ordered by name (`sortBy(env, "name")`).
  static func variables(
    pod: Pod, container: Container, configMaps: [String: ConfigMap]
  ) -> [Variable] {
    let ordered = (container.env ?? []).enumerated().sorted { left, right in
      left.element.name == right.element.name ? left.offset < right.offset : left.element.name < right.element.name
    }.map(\.element)
    return ordered.map { variable in
      Variable(name: variable.name, value: value(of: variable, pod: pod, container: container, configMaps: configMaps))
    }
  }

  static func value(of variable: EnvVar, pod: Pod, container: Container, configMaps: [String: ConfigMap]) -> Value {
    if let value = variable.value, !value.isEmpty { return .text(value) }
    guard let from = variable.valueFrom else { return .text("") }
    if let ref = from["fieldRef"] {
      let path = ref["fieldPath"]?.stringValue ?? ""
      return .text(resolvePodField(pod, path) ?? "fieldRef(\(path))")
    }
    if let ref = from["resourceFieldRef"] {
      return .text(resourceField(ref, pod: pod, container: container))
    }
    if let ref = from["secretKeyRef"], let name = ref["name"]?.stringValue, !name.isEmpty {
      return .secret(name: name, key: ref["key"]?.stringValue ?? "")
    }
    if let ref = from["configMapKeyRef"], let name = ref["name"]?.stringValue, !name.isEmpty {
      let key = ref["key"]?.stringValue ?? ""
      if let found = configMaps[name]?.data?[key] { return .text(found) }
      return .text("configMapKeyRef(\(name))[\(key)])")
    }
    return .text("")
  }

  /// `resolvePodRef`: the value of a path of the pod, such as `metadata.name` or `status.podIPs`.
  static func resolvePodField(_ pod: Pod, _ path: String) -> String? {
    guard let data = try? JSONEncoder().encode(pod), let root = try? JSONValue.parse(data) else { return nil }
    var current: JSONValue? = root
    for token in pathTokens(path) {
      switch token {
      case .key(let key): current = current?[key]
      case .index(let index): current = current?.arrayItems.flatMap { $0.indices.contains(index) ? $0[index] : nil }
      }
    }
    switch current {
    case .string(let text): return text
    case .number: return current?.scalarText
    case .array(let items):
      if items.allSatisfy({ $0.scalarText != nil && $0.stringValue != nil || $0.numberItem != nil }) {
        return items.compactMap(\.scalarText).joined(separator: ",")
      }
      if items.allSatisfy({ $0["ip"] != nil }) { return items.compactMap { $0["ip"]?.stringValue }.joined(separator: ",") }
      return nil
    default: return nil
    }
  }

  enum PathToken: Equatable {
    case key(String)
    case index(Int)
  }

  /// `toPath` of lodash: `a.b`, `a['b.c']`, `a[0]`.
  static func pathTokens(_ path: String) -> [PathToken] {
    var tokens: [PathToken] = []
    var current = ""
    var characters = Array(path)[...]
    func flush() {
      if !current.isEmpty { tokens.append(.key(current)) }
      current = ""
    }
    while let character = characters.popFirst() {
      if character == "." {
        flush()
      } else if character == "[" {
        flush()
        var inner = ""
        while let next = characters.popFirst(), next != "]" { inner.append(next) }
        if let quote = inner.first, quote == "'" || quote == "\"", inner.last == quote, inner.count >= 2 {
          tokens.append(.key(String(inner.dropFirst().dropLast())))
        } else if let index = Int(inner) {
          tokens.append(.index(index))
        } else {
          tokens.append(.key(inner))
        }
      } else {
        current.append(character)
      }
    }
    flush()
    return tokens
  }

  /// `resourceFieldRef`: the limit or request of a container, divided by the divisor and rounded.
  static func resourceField(_ ref: JSONValue, pod: Pod, container: Container) -> String {
    let containerName = ref["containerName"]?.stringValue
    let resource = ref["resource"]?.stringValue ?? ""
    let divisor = ref["divisor"]?.scalarText
    let target =
      containerName.flatMap { name in pod.allContainers.first { $0.name == name } } ?? (containerName == nil ? container : nil)
    if let resources = target?.resources {
      let quotient = resolveResource(resources, resource) / (divisorNumber(divisor) ?? 1)
      if quotient.isFinite, quotient != 0, quotient.rounded() != 0 {
        return String(Int(quotient.rounded()))
      }
    }
    let info = (divisorNumber(divisor) ?? 0) > 1 ? " / \(divisor ?? "")" : ""
    if let containerName { return "resourceFieldRef(\(containerName): \(resource)\(info)))" }
    return "resourceFieldRef(\(resource)\(info)))"
  }

  private static func divisorNumber(_ text: String?) -> Double? {
    guard let text, let number = Double(text), number != 0 else { return nil }
    return number
  }

  /// `resolveResourcesRef`: `limits.cpu` and `requests.memory` of the resources, `NaN` when unset.
  static func resolveResource(_ resources: ResourceRequirements, _ ref: String) -> Double {
    let parts = pathTokens(ref)
    guard case .key(let group)? = parts.first, case .key(let name)? = parts.last, parts.count == 2 else { return .nan }
    let map = group == "limits" ? resources.limits : group == "requests" ? resources.requests : nil
    guard let value = map?[name] else { return .nan }
    if name.contains("memory") || name.contains("storage") { return KubeQuantity.bytes(value) ?? .nan }
    if name.contains("cpu") { return (KubeQuantity.cpuCores(value) ?? 0).rounded(.up) }
    return Double(value) ?? .nan
  }

  /// The variables of `envFrom`: every key of each config map or secret, with its prefix.
  static func fromVariables(
    container: Container, configMaps: [String: ConfigMap], secrets: [String: Secret]
  ) -> [Variable] {
    (container.envFrom ?? []).flatMap { source -> [Variable] in
      let prefix = source["prefix"]?.stringValue ?? ""
      if let name = source["configMapRef"]?["name"]?.stringValue, !name.isEmpty {
        guard let map = configMaps[name] else { return [] }
        return JSKeyOrder.entries(map.data ?? [:]).map { Variable(name: prefix + $0.key, value: .text($0.value)) }
      }
      if let name = source["secretRef"]?["name"]?.stringValue, !name.isEmpty {
        guard let secret = secrets[name] else { return [] }
        return secret.keys.map { Variable(name: prefix + $0, value: .secret(name: name, key: $0)) }
      }
      return []
    }
  }

  /// `base64.decode` of a secret value, or the value when it is not base64.
  static func decodeSecret(_ value: String?) -> String {
    guard let value else { return "" }
    guard let data = Data(base64Encoded: value), let text = String(data: data, encoding: .utf8) else { return value }
    return text
  }
}

/// The Environment row of a container.
struct PodContainerEnvironment: View {
  let pod: Pod
  let container: Container
  let context: ResourceContext
  @State private var configMaps: [String: ConfigMap] = [:]
  @State private var secrets: [String: Secret] = [:]

  var body: some View {
    let namespace = pod.namespace
    let variables =
      PodEnvironment.variables(pod: pod, container: container, configMaps: configMaps)
      + PodEnvironment.fromVariables(container: container, configMaps: configMaps, secrets: secrets)
    DetailRow("Environment") {
      VStack(alignment: .leading, spacing: 2) {
        ForEach(Array(variables.enumerated()), id: \.offset) { _, variable in
          HStack(alignment: .firstTextBaseline, spacing: 0) {
            Text(variable.name).fontWeight(.semibold)
            Text(" : ")
            switch variable.value {
            case .text(let text): Text(text)
            case .secret(let name, let key):
              PodSecretKey(name: name, key: key, namespace: namespace, context: context)
                .id("\(pod.id)/\(name)/\(key)")
            }
          }
        }
      }
    }
    .task(id: PodEnvironment.references(of: container)) {
      await load(namespace: namespace)
    }
  }

  private func load(namespace: String?) async {
    let client = context.session.client
    for reference in PodEnvironment.references(of: container).sorted(by: { $0.name < $1.name }) {
      switch reference.kind {
      case "ConfigMap":
        if let map = try? await client.get(
          ConfigMap.self, resource: ConfigMap.resource, name: reference.name, namespace: namespace)
        {
          configMaps[reference.name] = map
        }
      default:
        if let secret = try? await client.get(
          Secret.self, resource: Secret.resource, name: reference.name, namespace: namespace)
        {
          secrets[reference.name] = secret
        }
      }
    }
  }
}

/// `secret(name)[key]` with a button that fetches the secret and shows the value (`SecretKey`).
struct PodSecretKey: View {
  let name: String
  let key: String
  let namespace: String?
  let context: ResourceContext
  @State private var value: String?
  @State private var isLoading = false

  var body: some View {
    if let value {
      Text(value)
    } else {
      HStack(spacing: 4) {
        Text("secret(\(name))[\(key)]")
        Button {
          Task { await show() }
        } label: {
          Image(systemName: "eye")
        }
        .buttonStyle(.borderless)
        .disabled(isLoading)
        .help("Show")
        .accessibilityLabel("Show \(key) of secret \(name)")
      }
    }
  }

  private func show() async {
    isLoading = true
    defer { isLoading = false }
    do {
      let secret = try await context.session.client.get(
        Secret.self, resource: Secret.resource, name: name, namespace: namespace)
      let decoded = PodEnvironment.decodeSecret(secret.data?[key])
      value = decoded.isEmpty ? nil : decoded
    } catch {
      value = "\(error)"
    }
  }
}
