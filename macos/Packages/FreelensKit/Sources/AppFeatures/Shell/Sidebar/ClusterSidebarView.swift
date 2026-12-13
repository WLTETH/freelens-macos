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
/// A click on an item with children opens or closes them; the app keeps which items are open, per
/// cluster. A click on another item opens its page. The selection only shows the active page:
/// the deepest active item that is in view, so that a closed group with the active page inside it
/// shows as selected, as in the Electron app. A click on a group does not keep it selected. The
/// arrow keys move the selection without opening anything, and Return opens the selected item, as
/// Tab and Return do on the links of the Electron sidebar. Top-level items can be dragged to
/// change their order.
struct ClusterSidebarView: View {
  let model: ShellModel
  let clusterId: String
  /// The items of the cluster that the app provides, before the ones that features and extensions
  /// add to `ShellModel.clusterSidebarItems`. It runs while the view builds, so that a change of
  /// what it reads updates the sidebar.
  var builtInItems: @MainActor () -> [SidebarItemRegistration] = { [] }
  @State private var selection: String?
  @State private var dropTarget: String?

  var body: some View {
    let items = builtInItems() + model.clusterSidebarItems
    let allNodes = SidebarTree.build(model.decorateClusterSidebarItems?(items) ?? items)
    let nodes = allNodes.filter(\.isShownInTree)
    let active = Self.activeLeaf(in: nodes) { model.sidebarStorage.isExpanded($0, in: clusterId) }
    VStack(spacing: 0) {
      SidebarClusterHeader(model: model, entity: model.entities[clusterId])
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
      List(selection: $selection) {
        ForEach(nodes) { node in
          SidebarNodeView(model: model, scope: clusterId, node: node, resetSelection: { selection = active })
            .modifier(
              TopLevelReorder(
                node: node, keys: allNodes.map(\.orderKey), model: model, dropTarget: $dropTarget))
        }
      }
      .listStyle(.sidebar)
      .contextMenu(forSelectionType: String.self) { _ in
      } primaryAction: { ids in
        guard let id = ids.first, let node = Self.find(id, in: nodes) else { return }
        open(node)
      }
    }
    .onChange(of: active, initial: true) {
      selection = active
    }
    .accessibilityElement(children: .contain)
    .accessibilityLabel("Cluster sidebar")
  }

  private func open(_ node: SidebarNode) {
    if node.isExpandable {
      model.sidebarStorage.toggleExpanded(node.id, in: clusterId)
    } else {
      node.registration.action()
    }
  }

  /// The deepest active item that is in view: a group that is closed stands for the active item
  /// inside it. Every group counts as open unless `isExpanded` says otherwise.
  static func activeLeaf(in nodes: [SidebarNode], isExpanded: (String) -> Bool = { _ in true }) -> String? {
    for node in nodes where node.isShownInTree && node.isActive {
      let shown = node.children.filter(\.isShownInTree)
      guard !shown.isEmpty, isExpanded(node.id) else { return node.id }
      return activeLeaf(in: shown, isExpanded: isExpanded) ?? node.id
    }
    return nil
  }

  static func find(_ id: String, in nodes: [SidebarNode]) -> SidebarNode? {
    for node in nodes {
      if node.id == id { return node }
      if let found = find(id, in: node.children) { return found }
    }
    return nil
  }
}

/// An item of the tree: a group that opens and closes, or a link that opens its page.
struct SidebarNodeView: View {
  let model: ShellModel
  let scope: String
  let node: SidebarNode
  /// Puts the selection back on the active page. A click selects the row it lands on, and a group
  /// is not a page.
  let resetSelection: () -> Void

  var body: some View {
    if node.isExpandable {
      DisclosureGroup(isExpanded: expanded) {
        ForEach(node.children.filter(\.isShownInTree)) { child in
          SidebarNodeView(model: model, scope: scope, node: child, resetSelection: resetSelection)
        }
      } label: {
        SidebarRow(node: node, favorites: nil)
          .simultaneousGesture(
            TapGesture().onEnded {
              expanded.wrappedValue.toggle()
              // After the list has set its selection for the click.
              Task { @MainActor in resetSelection() }
            })
          .accessibilityAction { expanded.wrappedValue.toggle() }
          .tag(node.id)
      }
    } else {
      SidebarRow(node: node, favorites: model.sidebarFavorites)
        // A click opens the page and also selects the row, so that the list takes the focus
        // for the arrow keys. The arrow keys move the selection without opening anything.
        .simultaneousGesture(TapGesture().onEnded { node.registration.action() })
        .accessibilityAction { node.registration.action() }
        .accessibilityAddTraits(.isLink)
        .tag(node.id)
    }
  }

  private var expanded: Binding<Bool> {
    Binding {
      model.sidebarStorage.isExpanded(node.id, in: scope)
    } set: { isExpanded in
      if isExpanded != model.sidebarStorage.isExpanded(node.id, in: scope) {
        model.sidebarStorage.toggleExpanded(node.id, in: scope)
      }
    }
  }
}

/// Lets a top-level item be dragged onto another one to take its place in the saved order.
private struct TopLevelReorder: ViewModifier {
  let node: SidebarNode
  /// The order keys of all top-level items, shown or not.
  let keys: [String]
  let model: ShellModel
  @Binding var dropTarget: String?

  func body(content: Content) -> some View {
    if let reorder = model.reorderSidebar {
      content
        .draggable(SidebarDragItem(key: node.orderKey))
        .dropDestination(for: SidebarDragItem.self) { items, _ in
          guard let dragged = items.first?.key else { return false }
          reorder(dragged, node.orderKey, keys)
          return true
        } isTargeted: { targeted in
          dropTarget = targeted ? node.id : (dropTarget == node.id ? nil : dropTarget)
        }
        .overlay(alignment: .top) {
          if dropTarget == node.id {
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
  let node: SidebarNode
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
      if let favorites, favorites.canPin(node) {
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
    .contentShape(Rectangle())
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
            colorSeed: "\(entity.name)-\(entity.source ?? "undefined")", imageSrc: entity.iconSrc,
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
