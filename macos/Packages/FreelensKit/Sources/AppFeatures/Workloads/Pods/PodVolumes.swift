/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import DesignSystem
import Foundation
import KubeKit
import SidecarClient
import SwiftUI

extension JSONValue {
  var arrayItems: [JSONValue]? {
    if case .array(let items) = self { return items }
    return nil
  }

  var members: [String: JSONValue]? {
    if case .object(let members) = self { return members }
    return nil
  }

  var boolItem: Bool? {
    if case .bool(let value) = self { return value }
    return nil
  }

  var numberItem: Double? {
    if case .number(let value) = self { return value }
    return nil
  }

  /// A number, a string or a boolean as the text a details row shows.
  var scalarText: String? {
    switch self {
    case .string(let value): value
    case .bool(let value): String(value)
    case .number(let value): value == value.rounded() && abs(value) < 1e15 ? String(Int(value)) : String(value)
    case .null, .array, .object: nil
    }
  }
}

/// One row of the details of a volume.
enum PodVolumeRow: Equatable {
  case value(name: String, text: String)
  /// A link to an object in the namespace of the pod.
  case link(name: String, kind: String, apiVersion: String, target: String)
  case list(name: String, items: [String])
  case labels(name: String, labels: [String])
  case yaml(name: String, text: String)
  case title(String)
}

/// The rows the details of a pod show for a volume (`VolumeVariant`): the kind, then the fields of
/// the kind. The common kinds have the rows of the Electron app; the others show the fields of the
/// source as they are.
enum PodVolumes {
  /// `deprecatedVolumeTypes`.
  static let deprecated: Set<String> = ["flocker", "gitRepo", "quobyte", "storageos"]

  static func rows(_ volume: PodVolume, pod: Pod) -> [PodVolumeRow] {
    guard let kind = volume.kind, let source = volume.source else { return [] }
    var rows: [PodVolumeRow] = [.value(name: "Kind", text: kind)]
    rows += variantRows(kind: kind, source: source, volume: volume, pod: pod)
    return rows
  }

  /// `displayMode`.
  static func mode(_ value: Double) -> String { "0o" + String(Int(value), radix: 8) }

  static func variantRows(kind: String, source: JSONValue, volume: PodVolume, pod: Pod) -> [PodVolumeRow] {
    switch kind {
    case "configMap":
      return link("Name", "ConfigMap", source["name"]?.stringValue)
    case "secret":
      var rows = link("Name", "Secret", source["secretName"]?.stringValue)
      let keys = (source["items"]?.arrayItems ?? []).compactMap { $0["key"]?.stringValue }
      if !keys.isEmpty { rows.append(.list(name: "Items", items: keys)) }
      rows.append(.value(name: "Default File Mode", text: mode(source["defaultMode"]?.numberItem ?? 0o644)))
      rows.append(.value(name: "Optional", text: String(source["optional"]?.boolItem ?? false)))
      return rows
    case "persistentVolumeClaim":
      return link("Name", "PersistentVolumeClaim", source["claimName"]?.stringValue)
    case "emptyDir":
      var rows: [PodVolumeRow] = [
        .value(
          name: "Medium",
          text: source["medium"]?.stringValue.flatMap { $0.isEmpty ? nil : $0 } ?? "<node's default medium>")
      ]
      if let limit = source["sizeLimit"]?.scalarText, !limit.isEmpty { rows.append(.value(name: "Size Limit", text: limit)) }
      return rows
    case "hostPath":
      return [
        .value(name: "Node's Host Filesystem Path", text: source["path"]?.stringValue ?? ""),
        .value(
          name: "Check Behaviour",
          text: source["type"]?.stringValue.flatMap { $0.isEmpty ? nil : $0 } ?? "-- none --"),
      ]
    case "downwardAPI":
      return [.list(name: "Items", items: (source["items"]?.arrayItems ?? []).compactMap { $0["path"]?.stringValue })]
    case "image":
      var rows: [PodVolumeRow] = []
      if let reference = source["reference"]?.stringValue, !reference.isEmpty {
        rows.append(.value(name: "OCI Reference", text: reference))
      }
      if let policy = source["pullPolicy"]?.stringValue, !policy.isEmpty {
        rows.append(.value(name: "Pull Policy", text: policy))
      }
      return rows
    case "ephemeral":
      let template = source["volumeClaimTemplate"]
      let metadata = template?["metadata"]
      return [
        .value(name: "PVC Template Name", text: "\(pod.name)-\(volume.name)"),
        .labels(name: "Template Labels", labels: labelStrings(metadata?["labels"])),
        .labels(name: "Template Annotations", labels: labelStrings(metadata?["annotations"])),
        .yaml(name: "Template PVC Spec", text: template?["spec"].map(KubeYAML.dump) ?? ""),
      ]
    case "projected":
      return projectedRows(source)
    default:
      return genericRows(source)
    }
  }

  private static func link(_ name: String, _ kind: String, _ target: String?) -> [PodVolumeRow] {
    guard let target, !target.isEmpty else { return [] }
    return [.link(name: name, kind: kind, apiVersion: "v1", target: target)]
  }

  private static func labelStrings(_ value: JSONValue?) -> [String] {
    JSKeyOrder.entries(value?.members ?? [:]).map { "\($0.key)=\($0.value.scalarText ?? "")" }
  }

  private static func projectedRows(_ source: JSONValue) -> [PodVolumeRow] {
    var rows: [PodVolumeRow] = []
    if let mode = source["defaultMode"]?.numberItem {
      rows.append(.value(name: "Default Mount Mode", text: Self.mode(mode)))
    }
    rows.append(.title("Sources"))
    for entry in source["sources"]?.arrayItems ?? [] {
      if let secret = entry["secret"] {
        rows.append(.title("Secret"))
        rows.append(.value(name: "Name", text: secret["name"]?.stringValue ?? ""))
        rows.append(.list(name: "Items", items: mapped(secret["items"], withMode: true)))
      }
      if let downward = entry["downwardAPI"] {
        rows.append(.title("Downward API"))
        rows.append(
          .list(name: "Items", items: (downward["items"]?.arrayItems ?? []).compactMap { $0["path"]?.stringValue }))
      }
      if let map = entry["configMap"] {
        rows.append(.title("Config Map"))
        rows.append(.value(name: "Name", text: map["name"]?.stringValue ?? ""))
        rows.append(.list(name: "Items", items: mapped(map["items"], withMode: false)))
      }
      if let token = entry["serviceAccountToken"] {
        rows.append(.title("Service Account Token"))
        if let audience = token["audience"]?.stringValue, !audience.isEmpty {
          rows.append(.value(name: "Audience", text: audience))
        }
        rows.append(.value(name: "Expiration", text: "\(token["expirationSeconds"]?.scalarText ?? "3600")s"))
        rows.append(.value(name: "Path", text: token["path"]?.stringValue ?? ""))
      }
    }
    return rows
  }

  /// "key⇢path", with the file mode in parentheses when the item sets one.
  private static func mapped(_ items: JSONValue?, withMode: Bool) -> [String] {
    (items?.arrayItems ?? []).map { item in
      var text = "\(item["key"]?.stringValue ?? "")⇢\(item["path"]?.stringValue ?? "")"
      if withMode, let mode = item["mode"]?.numberItem { text += " (\(Self.mode(mode)))" }
      return text
    }
  }

  /// The fields of a source we have no rows for: scalars as values, lists of text as lists, the rest
  /// as YAML, each under its name in words.
  static func genericRows(_ source: JSONValue) -> [PodVolumeRow] {
    JSKeyOrder.entries(source.members ?? [:]).map { key, value in
      let name = startCase(key)
      if let text = value.scalarText { return .value(name: name, text: text) }
      if let items = value.arrayItems, items.allSatisfy({ $0.scalarText != nil }) {
        return .list(name: name, items: items.compactMap(\.scalarText))
      }
      return .yaml(name: name, text: KubeYAML.dump(value))
    }
  }

  /// `startCase`: "volumeID" is "Volume ID".
  static func startCase(_ key: String) -> String {
    var words: [String] = []
    var current = ""
    let characters = Array(key)
    for (index, character) in characters.enumerated() {
      let previous = index > 0 ? characters[index - 1] : nil
      let next = index + 1 < characters.count ? characters[index + 1] : nil
      let startsWord =
        character.isUppercase
        && (previous?.isLowercase == true || previous?.isNumber == true
          || (previous?.isUppercase == true && next?.isLowercase == true))
      if character == "_" || character == "-" {
        if !current.isEmpty { words.append(current) }
        current = ""
      } else {
        if startsWord, !current.isEmpty {
          words.append(current)
          current = ""
        }
        current.append(character)
      }
    }
    if !current.isEmpty { words.append(current) }
    return words.map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: " ")
  }
}

/// The volumes of a pod at the end of its details (`PodVolumes`).
struct PodVolumesSection: View {
  let pod: Pod
  let context: ResourceContext

  var body: some View {
    if !pod.volumes.isEmpty {
      DetailSectionTitle("Volumes")
      ForEach(Array(pod.volumes.enumerated()), id: \.offset) { _, volume in
        VStack(alignment: .leading, spacing: 0) {
          Label(volume.name, systemImage: "externaldrive")
            .font(.subheadline.weight(.semibold))
            .padding(.vertical, 6)
          let rows = PodVolumes.rows(volume, pod: pod)
          if rows.isEmpty {
            Text("Error! Unknown pod volume kind")
          }
          ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
            PodVolumeRowView(row: row, pod: pod, context: context)
          }
        }
      }
    }
  }
}

struct PodVolumeRowView: View {
  let row: PodVolumeRow
  let pod: Pod
  let context: ResourceContext

  var body: some View {
    switch row {
    case .value(let name, let text):
      if name == "Kind", PodVolumes.deprecated.contains(text) {
        DetailRow(name) {
          HStack(spacing: 4) {
            Text(text)
            Image(systemName: "exclamationmark.triangle")
              .help("Deprecated")
              .accessibilityLabel("Deprecated")
          }
        }
      } else {
        DetailRow(name, value: text)
      }
    case .link(let name, let kind, let apiVersion, let target):
      DetailRow(name) {
        ResourceCells.link(
          target, to: context.link(kind: kind, apiVersion: apiVersion, name: target, namespace: pod.namespace),
          context: context)
      }
    case .list(let name, let items):
      if !items.isEmpty {
        DetailRow(name) {
          VStack(alignment: .leading, spacing: 2) {
            ForEach(Array(items.enumerated()), id: \.offset) { _, item in Text("• \(item)") }
          }
        }
      }
    case .labels(let name, let labels):
      DetailLabelsRow(name, labels: labels)
    case .yaml(let name, let text):
      DetailRow(name) {
        Text(text)
          .font(.system(.callout, design: .monospaced))
      }
    case .title(let title):
      DetailSectionTitle(title, size: .subtitle)
    }
  }
}
