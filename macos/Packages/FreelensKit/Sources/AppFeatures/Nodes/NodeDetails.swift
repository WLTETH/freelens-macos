/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import DesignSystem
import Foundation
import KubeKit
import SwiftUI

/// What the details of a node show that needs a little logic (`NodeDetailsResources`, `node-images.ts`).
enum NodeDetailsLogic {
  /// `NodeDetailsResources`: the entries of capacity or allocatable in the order the cluster sent them. The
  /// memory and the storage show in binary units, with the value as the tooltip.
  static func resources(_ values: [String: String]?) -> [(name: String, value: String, tooltip: String?)] {
    guard let values else { return [] }
    return JSKeyOrder.entries(values).map { name, value in
      guard name == "ephemeral-storage" || name == "memory" else { return (name, value, nil) }
      let converted = NodeLogic.bytesToUnits(KubeQuantity.bytes(value) ?? .nan)
      return converted == "N/A" ? (name, value, nil) : (name, converted, value)
    }
  }

  /// The number of images the kubelet reports in the status of its node when its configuration does not
  /// set `nodeStatusMaxImages`.
  static let defaultNodeStatusMaxImages = 50

  /// An image of the node: its names with a tag, and its names with a digest.
  struct Image: Equatable {
    var tags: [String]
    var digests: [String]
    var sizeBytes: Int?

    /// The name the list shows and sorts by: the first tag, or the first digest when there is no tag.
    var name: String { tags.first ?? digests.first ?? "" }

    /// The names shown: the tags, or the digests of an image that has none, as one pulled by digest.
    var references: [String] { tags.isEmpty ? digests : tags }
    /// The digests as the tooltip of an image with a tag.
    var digestTooltip: String? { tags.isEmpty ? nil : digests.joined(separator: ", ") }
  }

  /// `getNodeImages`.
  static func images(_ images: [ContainerImage]?) -> [Image] {
    (images ?? []).map { image in
      let names = image.names ?? []
      return Image(
        tags: names.filter { !$0.contains("@") }, digests: names.filter { $0.contains("@") }, sizeBytes: image.sizeBytes)
    }
  }

  /// `filterNodeImages`: the images with a name, tag or digest that contains `search`, ignoring case.
  static func filter(_ images: [Image], search: String) -> [Image] {
    let query = search.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    guard !query.isEmpty else { return images }
    return images.filter { image in (image.tags + image.digests).contains { $0.lowercased().contains(query) } }
  }

  enum ImageColumn { case name, size }

  /// The images in the order of a column; the default is the size, largest first.
  static func sorted(_ images: [Image], by column: ImageColumn, direction: SortDirection) -> [Image] {
    switch column {
    case .name: ListSorting.sorted(images, by: { .text($0.name) }, direction: direction)
    case .size: ListSorting.sorted(images, by: { .number(Double($0.sizeBytes ?? 0)) }, direction: direction)
    }
  }

  /// The Addresses row: `type: address` for each.
  static func addresses(_ node: Node) -> [String]? {
    node.status?.addresses.map { $0.map { "\($0.type): \($0.address)" } }
  }
}

/// The details of a node (`NodeDetails`), between its metadata and its events.
struct NodeDetailsSection: View {
  let node: Node
  let context: ResourceContext
  @State private var model = NodesPageModel()
  var drains: NodeDrains = .shared

  var body: some View {
    let status = node.status
    let info = status?.nodeInfo
    Group {
      if let addresses = NodeDetailsLogic.addresses(node) {
        DetailRow("Addresses") {
          VStack(alignment: .leading, spacing: 2) {
            ForEach(Array(addresses.enumerated()), id: \.offset) { _, line in Text(line) }
          }
        }
      }
      if let providerId = node.spec?.providerID, !providerId.isEmpty {
        DetailRow("Provider ID", value: providerId)
      }
      if let info {
        DetailRow("OS", value: "\(info.operatingSystem ?? "") (\(info.architecture ?? ""))")
        DetailRow("OS Image", value: info.osImage)
        DetailRow("Kernel version", value: info.kernelVersion)
        DetailRow("Container runtime", value: info.containerRuntimeVersion)
        DetailRow("Kubelet version", value: info.kubeletVersion)
      }
      if !node.taints.isEmpty {
        DetailLabelsRow("Taints", labels: node.taints.map(\.formatted))
      }
      ConfigConditionsRow(conditions: node.conditions)
      DetailSectionTitle("Capacity")
      NodeResourcesRows(values: status?.capacity)
      DetailSectionTitle("Allocatable")
      NodeResourcesRows(values: status?.allocatable)
      NodeImagesSection(images: NodeDetailsLogic.images(status?.images))
      WorkloadPodsSection(
        pods: model.pods.filter { $0.nodeName == node.name }, isLoaded: model.podsLoaded, context: context,
        ownerKind: "Node")
    }
    .task(id: context.clusterId) {
      await drains.loadInstallationId(context.resources.messaging)
      await model.runPods(session: context.session, notifications: context.resources.notifications)
    }
    .nodeDrainSheet(drains)
  }
}

/// The rows of capacity or allocatable.
struct NodeResourcesRows: View {
  let values: [String: String]?

  var body: some View {
    ForEach(Array(NodeDetailsLogic.resources(values).enumerated()), id: \.offset) { _, entry in
      DetailRow(entry.name) {
        Text(entry.value)
          .help(entry.tooltip ?? "")
      }
    }
  }
}

/// The images of the node with a filter, sortable by name and size (`NodeDetailsImages`).
struct NodeImagesSection: View {
  let images: [NodeDetailsLogic.Image]
  @State private var search = ""
  @State private var column = NodeDetailsLogic.ImageColumn.size
  @State private var direction = SortDirection.desc

  var body: some View {
    if !images.isEmpty {
      DetailSectionTitle("Images (\(images.count))")
      if images.count == NodeDetailsLogic.defaultNodeStatusMaxImages {
        Text(
          "The kubelet reports at most \(NodeDetailsLogic.defaultNodeStatusMaxImages) images of a node by default, the largest first (nodeStatusMaxImages). A smaller image can be on the node and not in this list."
        )
        .font(.caption)
        .foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
      }
      TextField("Filter images...", text: $search)
        .textFieldStyle(.roundedBorder)
        .accessibilityLabel("Filter images")
      let shown = NodeDetailsLogic.sorted(
        NodeDetailsLogic.filter(images, search: search), by: column, direction: direction)
      if shown.isEmpty {
        Text("No images match the filter.")
          .padding(8)
      } else {
        Grid(alignment: .topLeading, horizontalSpacing: 16, verticalSpacing: 6) {
          GridRow {
            header("Name", .name)
            header("Size", .size)
          }
          Divider()
          ForEach(Array(shown.enumerated()), id: \.offset) { _, image in
            GridRow {
              VStack(alignment: .leading, spacing: 2) {
                ForEach(image.references, id: \.self) { reference in
                  Text(reference)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(image.digestTooltip ?? reference)
                }
              }
              Text(image.sizeBytes.map { NodeLogic.bytesToUnits(Double($0)) } ?? "")
                .monospacedDigit()
            }
            .textSelection(.enabled)
          }
        }
        .padding(.vertical, 4)
      }
    }
  }

  private func header(_ title: String, _ target: NodeDetailsLogic.ImageColumn) -> some View {
    Button {
      if column == target {
        direction = direction == .asc ? .desc : .asc
      } else {
        column = target
        direction = .asc
      }
    } label: {
      HStack(spacing: 2) {
        Text(title)
        if column == target {
          Image(systemName: direction == .asc ? "chevron.up" : "chevron.down").imageScale(.small)
        }
      }
    }
    .buttonStyle(.plain)
    .foregroundStyle(.secondary)
    .accessibilityAddTraits(column == target ? .isSelected : [])
  }
}
