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
  case link(name: String, kind: String, apiVersion: String, target: String, namespace: String? = nil)
  case list(name: String, items: [String])
  case labels(name: String, labels: [String])
  case yaml(name: String, text: String)
  case title(String)
}

/// The rows the details of a pod show for a volume (`VolumeVariant`): the kind, then the fields of
/// the kind, each as in the variant component of the Electron app. A kind it has no component for
/// has no rows, and the view says the kind is unknown.
enum PodVolumes {
  /// `deprecatedVolumeTypes`.
  static let deprecated: Set<String> = ["flocker", "gitRepo", "quobyte", "storageos"]

  static func rows(_ volume: PodVolume, pod: Pod) -> [PodVolumeRow] {
    guard let kind = volume.kind, let source = volume.source else { return [] }
    guard let fields = variantRows(kind: kind, source: source, volume: volume, pod: pod) else { return [] }
    return [.value(name: "Kind", text: kind)] + fields
  }

  /// `displayMode`.
  static func mode(_ value: Double) -> String { "0o" + String(Int(value), radix: 8) }

  static func variantRows(kind: String, source: JSONValue, volume: PodVolume, pod: Pod) -> [PodVolumeRow]? {
    /// The text of a field, or the default the Electron component gives it.
    func text(_ key: String, _ fallback: String = "") -> String { source[key]?.scalarText ?? fallback }
    /// A boolean field as `toString()` shows it, false when unset.
    func flag(_ key: String) -> String { String(source[key]?.boolItem ?? false) }
    func strings(_ key: String) -> [String] { (source[key]?.arrayItems ?? []).compactMap(\.scalarText) }
    /// A link to the secret a reference names, in the namespace of the pod unless the reference has one.
    func secret(_ title: String, _ key: String) -> [PodVolumeRow] {
      guard let name = source[key]?["name"]?.stringValue, !name.isEmpty else { return [] }
      return [.link(name: title, kind: "Secret", apiVersion: "v1", target: name, namespace: source[key]?["namespace"]?.stringValue)]
    }
    func row(_ name: String, _ value: String) -> PodVolumeRow { .value(name: name, text: value) }
    func shown(_ name: String, _ key: String) -> [PodVolumeRow] {
      guard let value = source[key]?.scalarText, !value.isEmpty else { return [] }
      return [row(name, value)]
    }

    switch kind {
    case "awsElasticBlockStore":
      return [row("Volume ID", text("volumeID")), row("Filesystem Type", text("fsType", "ext4"))]
    case "azureDisk":
      let diskKind = text("kind", "Shared")
      let managed = diskKind == "Managed"
      return [
        row(managed ? "Disk Name" : "VHD blob Name", text("diskName")),
        row(managed ? "Resource ID" : "Disk URI", text("diskURI")), row("Kind", diskKind),
        row("Caching Mode", text("cachingMode", "None")), row("Filesystem Type", text("fsType", "ext4")),
        row("Readonly", flag("readonly")),
      ]
    case "azureFile":
      return [
        row("Secret Name", text("secretName")), row("Share Name", text("shareName")),
        row("Namespace of Secret", text("secretNamespace", "default")), row("Readonly", flag("readOnly")),
      ]
    case "cephfs":
      var rows: [PodVolumeRow] = [
        .list(name: "Monitors", items: strings("monitors")), row("Mount Path", text("path", "/")),
        row("Username", text("user", "admin")),
      ]
      rows += source["secretRef"] != nil
        ? secret("Secret", "secretRef") : [row("Secret Filepath", text("secretFile", "/etc/ceph/user.secret"))]
      rows.append(row("Readonly", flag("readOnly")))
      return rows
    case "cinder":
      return [row("Volume ID", text("volumeID")), row("Filesystem Type", text("fsType", "ext4"))]
    case "csi":
      var rows: [PodVolumeRow] = [
        row("Driver", text("driver")), row("ReadOnly", flag("readOnly")), row("Filesystem Type", text("fsType", "ext4")),
      ]
      rows += secret("Controller Publish Secret", "controllerPublishSecretRef")
      rows += secret("Controller Expand Secret", "controllerExpandSecretRef")
      rows += secret("Node Publish Secret", "nodePublishSecretRef")
      rows += secret("Node Stage Secret", "nodeStageSecretRef")
      rows += JSKeyOrder.entries(source["volumeAttributes"]?.members ?? [:]).map { row($0.key, $0.value.scalarText ?? "") }
      return rows
    case "fc":
      return [
        .list(name: "Target World Wide Names", items: strings("targetWWNs")), row("Logical Unit Number", text("lun")),
        row("Filesystem Type", text("fsType", "ext4")), row("Readonly", flag("readOnly")),
      ]
    case "flexVolume":
      var rows: [PodVolumeRow] = [
        row("Driver", text("driver")),
        row("Filesystem Type", source["fsType"]?.stringValue.flatMap { $0.isEmpty ? nil : $0 } ?? "-- system default --"),
      ]
      rows += secret("Secret", "secretRef")
      rows.append(row("Readonly", flag("readOnly")))
      rows += JSKeyOrder.entries(source["options"]?.members ?? [:]).map { row("Option: \($0.key)", $0.value.scalarText ?? "") }
      return rows
    case "flocker":
      return [row("Dataset Name", text("datasetName"))]
    case "gcePersistentDisk":
      return [row("Persistent Disk Name", text("pdName")), row("Filesystem Type", text("fsType", "ext4"))]
    case "gitRepo":
      return [row("Repository URL", text("repository")), row("Commit Hash", text("revision"))]
    case "glusterfs":
      return [
        row("Endpoints object name", text("endpoints")), row("Glusterfs volume name", text("path")),
        row("Readonly Mountpoint", flag("readOnly")),
      ]
    case "iscsi":
      var rows: [PodVolumeRow] = [
        row("Target Address", text("targetPortal")), row("iSCSI qualified name", text("iqn")),
        row("Logical Unit Number", text("lun")), row("Filesystem Type", text("fsType", "ext4")),
        row("Readonly", flag("readOnly")),
      ]
      if source["chapAuthDiscovery"]?.boolItem == true { rows.append(row("CHAP Discovery Authentication", "true")) }
      if source["chapAuthSession"]?.boolItem == true { rows.append(row("CHAP Session Authentication", "true")) }
      if let name = source["secretRef"]?["name"]?.stringValue, !name.isEmpty { rows.append(row("CHAP Secret", name)) }
      return rows
    case "local":
      return [row("Path", text("path"))]
    case "nfs":
      return [row("Server", text("server")), row("Path", text("path")), row("Readonly", flag("readOnly"))]
    case "photonPersistentDisk":
      return [row("Persistent Disk ID", text("pdID")), row("Filesystem Type", text("fsType", "ext4"))]
    case "portworxVolume":
      return [row("Volume ID", text("volumeID")), row("Filesystem Type", text("fsType", "ext4")), row("Readonly", flag("readOnly"))]
    case "quobyte":
      var rows: [PodVolumeRow] = [
        row("Registry", text("registry")), row("Volume", text("volume")), row("Readonly", flag("readOnly")),
        row("User", text("user", "serviceaccount")), row("Group", source["group"]?.scalarText ?? "-- no group --"),
      ]
      rows += shown("Tenant", "tenant")
      return rows
    case "rbd":
      var rows: [PodVolumeRow] = [
        .list(name: "Ceph Monitors", items: strings("monitors")), row("Image", text("image")),
        row("Filesystem Type", text("fsType", "ext4")), row("Pool", text("pool", "rbd")), row("User", text("user", "admin")),
      ]
      rows += source["secretRef"] != nil
        ? secret("Authentication Secret", "secretRef") : [row("Keyright Path", text("keyring", "/etc/ceph/keyright"))]
      rows.append(row("Readonly", flag("readOnly")))
      return rows
    case "scaleIO":
      var rows: [PodVolumeRow] = [row("Gateway", text("gateway")), row("System", text("system"))]
      rows += secret("Name", "secretRef")
      rows.append(row("SSL Enabled", flag("sslEnabled")))
      rows += shown("Protection Domain Name", "protectionDomain")
      rows += shown("Storage Pool", "storagePool")
      let mode = text("storageMode", "ThinProvisioned")
      if !mode.isEmpty { rows.append(row("Storage Mode", mode)) }
      rows += [row("Volume Name", text("volumeName")), row("Filesystem Type", text("fsType", "xfs")), row("Readonly", flag("readOnly"))]
      return rows
    case "storageos":
      let name = text("volumeName")
      let namespace = source["volumeNamespace"]?.stringValue
      var rows: [PodVolumeRow] = [row("Volume Name", name)]
      if namespace != "default" {
        let shownNamespace = namespace == name ? "- no default behaviour -" : (namespace.flatMap { $0.isEmpty ? nil : $0 } ?? pod.namespace ?? "")
        rows.append(row("Volume Namespace", shownNamespace))
      }
      rows += [row("Filesystem type", text("fsType", "ext4")), row("Readonly", flag("readOnly"))]
      rows += secret("Secret", "secretRef")
      return rows
    case "vsphereVolume":
      var rows: [PodVolumeRow] = [
        row("Virtual Machine Disk Volume", text("volumePath")), row("Filesystem type", text("fsType", "ext4")),
      ]
      rows += shown("Storage Policy Based Management Profile Name", "storagePolicyName")
      rows += shown("Storage Policy Based Management Profile ID", "storagePolicyID")
      return rows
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
      return nil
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
    case .link(let name, let kind, let apiVersion, let target, let namespace):
      DetailRow(name) {
        ResourceCells.link(
          target, to: context.link(kind: kind, apiVersion: apiVersion, name: target, namespace: namespace ?? pod.namespace),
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
