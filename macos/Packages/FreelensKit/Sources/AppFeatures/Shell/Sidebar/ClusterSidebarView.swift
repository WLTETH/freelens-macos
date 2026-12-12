/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import DesignSystem
import SwiftUI

/// What the sidebar needs for the pins of its items, which the favorites feature provides.
public struct SidebarFavorites {
  public var isFavorite: @MainActor (String) -> Bool
  /// Whether an item with no children shows a pin. The Electron app leaves out top-level items and
  /// the overview of the favorites.
  public var canPin: @MainActor (SidebarNode) -> Bool
  public var toggle: @MainActor (SidebarNode) -> Void

  public init(
    isFavorite: @escaping @MainActor (String) -> Bool,
    canPin: @escaping @MainActor (SidebarNode) -> Bool = { $0.registration.parentId != nil },
    toggle: @escaping @MainActor (SidebarNode) -> Void
  ) {
    self.isFavorite = isFavorite
    self.canPin = canPin
    self.toggle = toggle
  }
}

/// The sidebar of a cluster: the cluster with its menu, then the tree of pages.
///
/// A click on an item with children opens or closes them; the app keeps which items are open. A
/// click on another item opens its page. Top-level items can be dragged to change their order.
struct ClusterSidebarView: View {
  let model: ShellModel
  let clusterId: String
  @AppStorage("sidebar.expanded") private var expandedJSON = "{}"
  @State private var dropTarget: String?

  private var expanded: [String: Bool] {
    (try? JSONDecoder().decode([String: Bool].self, from: Data(expandedJSON.utf8))) ?? [:]
  }

  private func toggleExpanded(_ id: String) {
    var state = expanded
    state[id] = !(state[id] ?? false)
    if let data = try? JSONEncoder().encode(state), let json = String(data: data, encoding: .utf8) {
      expandedJSON = json
    }
  }

  var body: some View {
    let nodes = SidebarTree.build(model.clusterSidebarItems).filter(\.isShownInTree)
    let rows = flatten(nodes, depth: 0)
    VStack(spacing: 0) {
      SidebarClusterHeader(model: model, entity: model.entities[clusterId])
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
      List(selection: selection(rows: rows)) {
        ForEach(rows, id: \.node.id) { row in
          SidebarRow(
            node: row.node, depth: row.depth, isExpanded: expanded[row.node.id] ?? false,
            favorites: model.sidebarFavorites
          )
          .tag(row.node.id)
          .modifier(TopLevelReorder(row: row, nodes: nodes, model: model, dropTarget: $dropTarget))
        }
      }
      .listStyle(.sidebar)
    }
    .accessibilityElement(children: .contain)
    .accessibilityLabel("Cluster sidebar")
  }

  /// The selection is the active page. Choosing an item with children opens or closes them instead.
  private func selection(rows: [SidebarRow.Flat]) -> Binding<String?> {
    Binding {
      rows.last { $0.node.isActive && !$0.node.isExpandable }?.node.id
    } set: { id in
      guard let id, let row = rows.first(where: { $0.node.id == id }) else { return }
      if row.node.isExpandable {
        toggleExpanded(id)
      } else {
        row.node.registration.action()
      }
    }
  }

  private func flatten(_ nodes: [SidebarNode], depth: Int) -> [SidebarRow.Flat] {
    nodes.flatMap { node -> [SidebarRow.Flat] in
      let row = SidebarRow.Flat(node: node, depth: depth)
      guard node.isExpandable, expanded[node.id] ?? false else { return [row] }
      return [row] + flatten(node.children.filter(\.isShownInTree), depth: depth + 1)
    }
  }
}

/// Lets a top-level item be dragged onto another one to take its place in the saved order.
private struct TopLevelReorder: ViewModifier {
  let row: SidebarRow.Flat
  let nodes: [SidebarNode]
  let model: ShellModel
  @Binding var dropTarget: String?

  func body(content: Content) -> some View {
    if row.depth == 0, let reorder = model.reorderSidebar {
      content
        .draggable(SidebarDragItem(key: row.node.orderKey))
        .dropDestination(for: SidebarDragItem.self) { items, _ in
          guard let dragged = items.first?.key else { return false }
          reorder(dragged, row.node.orderKey, nodes.map(\.orderKey))
          return true
        } isTargeted: { targeted in
          dropTarget = targeted ? row.node.id : (dropTarget == row.node.id ? nil : dropTarget)
        }
        .overlay(alignment: .top) {
          if dropTarget == row.node.id {
            Rectangle().fill(Color.accentColor).frame(height: 2)
          }
        }
    } else {
      content
    }
  }
}

/// The order key of a dragged sidebar item.
struct SidebarDragItem: Codable, Transferable {
  let key: String

  static var transferRepresentation: some TransferRepresentation {
    CodableRepresentation(contentType: .data)
  }
}

struct SidebarRow: View {
  struct Flat {
    let node: SidebarNode
    let depth: Int
  }

  let node: SidebarNode
  let depth: Int
  let isExpanded: Bool
  let favorites: SidebarFavorites?

  var body: some View {
    HStack(spacing: 6) {
      Label {
        Text(node.registration.title)
      } icon: {
        if let symbol = node.registration.systemImage {
          Image(systemName: symbol)
        }
      }
      Spacer(minLength: 4)
      if node.isExpandable {
        Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
          .font(.caption)
          .foregroundStyle(.secondary)
          .accessibilityHidden(true)
      } else if let favorites, favorites.canPin(node) {
        let isFavorite = favorites.isFavorite(node.id)
        Button {
          favorites.toggle(node)
        } label: {
          Label(isFavorite ? "Unpin" : "Pin", systemImage: isFavorite ? "pin.slash" : "pin")
            .labelStyle(.iconOnly)
        }
        .buttonStyle(.borderless)
        .help(isFavorite ? "Unpin" : "Pin")
      }
    }
    .padding(.leading, CGFloat(depth) * 16)
    .accessibilityAddTraits(node.isExpandable ? [] : .isLink)
    .accessibilityValue(node.isExpandable ? (isExpanded ? "Expanded" : "Collapsed") : "")
  }
}

/// The cluster at the top of the sidebar, with a menu: Add to Hotbar or Remove from Hotbar, then
/// the actions of the cluster. While the catalog has not sent the cluster, it shows a placeholder.
struct SidebarClusterHeader: View {
  let model: ShellModel
  let entity: CatalogEntitySummary?

  var body: some View {
    if let entity {
      Menu {
        ObjectMenuButtons(items: model.menuItems(for: entity))
      } label: {
        HStack(spacing: 10) {
          EntityAvatar(
            title: entity.name, shortName: entity.displayShortName,
            colorSeed: "\(entity.name)-\(entity.source ?? "")", imageSrc: entity.iconSrc,
            material: entity.iconMaterial, background: entity.iconBackground)
          Text(entity.name)
            .font(.headline)
            .lineLimit(1)
            .truncationMode(.middle)
          Spacer(minLength: 0)
          Image(systemName: "chevron.down")
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .contentShape(Rectangle())
      }
      .menuStyle(.button)
      .buttonStyle(.plain)
      .menuIndicator(.hidden)
      .help(entity.name)
      .accessibilityLabel(entity.name)
    } else {
      HStack(spacing: 10) {
        EntityAvatar(title: "??", shortName: "??", colorSeed: "", background: "#808080")
        RoundedRectangle(cornerRadius: 3)
          .fill(.quaternary)
          .frame(height: 12)
      }
      .accessibilityElement(children: .ignore)
      .accessibilityLabel("Loading cluster")
    }
  }
}
