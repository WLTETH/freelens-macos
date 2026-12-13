/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import DesignSystem
import SwiftUI

/// The width of the hotbar column.
public let hotbarWidth: CGFloat = 64

/// The twelve cells of the active hotbar, and the selector that switches hotbars.
///
/// A click on an icon opens its entity. The context menu has Remove from Hotbar and the actions of
/// the entity. An icon can be dragged to another cell; VoiceOver offers the same move as actions.
struct HotbarView: View {
  let model: ShellModel
  @State private var targetedCell: Int?

  var body: some View {
    VStack(spacing: 0) {
      ScrollView(.vertical) {
        VStack(spacing: 0) {
          if let hotbar = model.activeHotbar {
            ForEach(Array(hotbar.items.enumerated()), id: \.offset) { index, item in
              cell(index: index, item: item, count: hotbar.items.count)
            }
          }
        }
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity)
      }
      .scrollIndicators(.automatic)
      HotbarSelector(model: model)
        .padding(.vertical, 8)
    }
    .frame(width: hotbarWidth)
    .accessibilityElement(children: .contain)
    .accessibilityLabel("Hotbar")
  }

  @ViewBuilder
  private func cell(index: Int, item: HotbarItem?, count: Int) -> some View {
    let isTargeted = targetedCell == index
    ZStack {
      RoundedRectangle(cornerRadius: 8, style: .continuous)
        .fill(.quaternary)
      if let item {
        HotbarIconButton(model: model, item: item, index: index, count: count)
          .draggable(item.entity.uid)
      }
    }
    .frame(width: 40, height: 40)
    .overlay {
      if isTargeted {
        RoundedRectangle(cornerRadius: 10, style: .continuous)
          .strokeBorder(Color.accentColor, lineWidth: 2)
          .padding(-3)
      }
    }
    .padding(.vertical, 6)
    .dropDestination(for: String.self) { uids, _ in
      guard let uid = uids.first, let hotbar = model.activeHotbar,
        let from = hotbar.items.firstIndex(where: { $0?.entity.uid == uid })
      else { return false }
      model.restackActiveHotbar(from: from, to: index)
      return true
    } isTargeted: { targeted in
      if targeted {
        targetedCell = index
      } else if targetedCell == index {
        targetedCell = nil
      }
    }
    .accessibilityHidden(item == nil)
  }
}

/// The icon of a hotbar cell. An entity that the catalog no longer has shows dimmed and only
/// offers Remove from Hotbar.
struct HotbarIconButton: View {
  let model: ShellModel
  let item: HotbarItem
  let index: Int
  let count: Int

  /// The seed of the colour, as the Electron hotbar builds it: the name and the source of the
  /// entity, with "local" for the source of an entity the catalog does not have, and the name
  /// alone when there is no source.
  static func colorSeed(entity: CatalogEntitySummary?, item: HotbarItem) -> String {
    let name = entity?.name ?? item.entity.name
    let source = entity.map { $0.source } ?? (item.entity.source ?? "local")
    guard let source, !source.isEmpty else { return name }
    return "\(name)-\(source)"
  }

  var body: some View {
    let entity = model.entities[item.entity.uid]
    let isActive = entity != nil && model.activeEntityId == item.entity.uid
    let title = entity?.name ?? item.entity.name
    let tooltip = entity?.hotbarTooltip ?? "\(item.entity.name) (\(item.entity.source ?? "local"))"

    Button {
      if let entity {
        model.run(entity)
      }
    } label: {
      EntityAvatar(
        title: title,
        shortName: entity?.displayShortName ?? item.entity.shortName
          ?? EntityAvatarStyle.defaultShortName(for: item.entity.name),
        colorSeed: Self.colorSeed(entity: entity, item: item),
        imageSrc: entity?.iconSrc, material: entity?.iconMaterial, background: entity?.iconBackground
      )
      .overlay {
        if isActive {
          RoundedRectangle(cornerRadius: 10, style: .continuous)
            .strokeBorder(Color.accentColor, lineWidth: 2)
            .padding(-3)
        }
      }
      .overlay(alignment: .topLeading) {
        if let entity, entity.isCluster {
          ClusterLight(isConnected: entity.isConnected)
            .offset(x: 3, y: 3)
        }
      }
      .overlay(alignment: .bottomTrailing) {
        if let entity {
          CatalogCategoryIconView(model.categories.icon(for: entity))
            .font(.system(size: 8, weight: .semibold))
            .foregroundStyle(.secondary)
            .frame(width: 9, height: 9)
            .frame(width: 15, height: 15)
            .background(.background, in: Circle())
            .offset(x: 5, y: 5)
        }
      }
      .opacity(entity == nil ? 0.4 : 1)
      .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
    .buttonStyle(.plain)
    .help(tooltip)
    .contextMenu {
      ObjectMenuButtons(items: menuItems(entity: entity))
    }
    .accessibilityLabel(tooltip)
    .accessibilityValue(entity?.isCluster == true ? (entity?.isConnected == true ? "Connected" : "Not connected") : "")
    .accessibilityAddTraits(isActive ? .isSelected : [])
    .accessibilityActions {
      if index > 0 {
        Button("Move Up") { model.restackActiveHotbar(from: index, to: index - 1) }
      }
      if index < count - 1 {
        Button("Move Down") { model.restackActiveHotbar(from: index, to: index + 1) }
      }
      ObjectMenuButtons(items: menuItems(entity: entity))
    }
  }

  private func menuItems(entity: CatalogEntitySummary?) -> [ObjectMenuItem] {
    let uid = item.entity.uid
    let remove = ObjectMenuItem(id: "remove-from-hotbar", title: "Remove from Hotbar", systemImage: "pin.slash") {
      [model] in model.removeFromActiveHotbar(uid)
    }
    guard let entity else { return [remove] }
    return [remove] + model.entityMenuItems(entity)
  }
}

/// The light of a cluster icon: filled while the cluster is connected.
struct ClusterLight: View {
  let isConnected: Bool

  var body: some View {
    Circle()
      .fill(isConnected ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.background))
      .overlay(Circle().strokeBorder(.secondary, lineWidth: isConnected ? 0 : 1))
      .frame(width: 8, height: 8)
      .accessibilityHidden(true)
  }
}

/// Switches to the previous or the next hotbar, and shows the number of the active one. A click on
/// the number opens the list of hotbars. After a switch, the name of the hotbar shows for a moment.
struct HotbarSelector: View {
  let model: ShellModel
  @State private var showsName = false
  @State private var switches = 0
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    let name = model.activeHotbar?.name ?? ""
    HStack(spacing: 0) {
      Button {
        model.switchToPreviousHotbar()
        announce()
      } label: {
        Label("Previous Hotbar", systemImage: "chevron.left")
      }
      .help("Previous Hotbar")

      HotbarIndex(model: model, name: name)
      .overlay(alignment: .top) {
        if showsName, !name.isEmpty {
          Text(name)
            .font(.caption)
            .fixedSize()
            .padding(.horizontal, 6)
            .padding(.vertical, 3)
            .background(.background, in: RoundedRectangle(cornerRadius: 4))
            .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(.separator))
            .offset(y: -26)
            .transition(reduceMotion ? .identity : .opacity)
            .accessibilityHidden(true)
        }
      }

      Button {
        model.switchToNextHotbar()
        announce()
      } label: {
        Label("Next Hotbar", systemImage: "chevron.right")
      }
      .help("Next Hotbar")
    }
    .labelStyle(.iconOnly)
    .buttonStyle(.borderless)
    .task(id: switches) {
      guard switches > 0 else { return }
      showsName = true
      try? await Task.sleep(for: .milliseconds(1500))
      if !Task.isCancelled {
        showsName = false
      }
    }
  }

  private func announce() {
    switches += 1
    if let name = model.activeHotbar?.name {
      AccessibilityNotification.Announcement(name).post()
    }
  }
}

/// The number of the active hotbar. A click opens the list of hotbars, once the app has one.
struct HotbarIndex: View {
  let model: ShellModel
  let name: String

  var body: some View {
    let label = Text(model.hotbarStore.activeDisplayIndex)
      .font(.caption.weight(.semibold).monospacedDigit())
      .frame(minWidth: 18)
    Group {
      if let open = model.openHotbarSwitcher {
        Button(action: open) { label }
          .buttonStyle(.borderless)
      } else {
        label
      }
    }
    .help(name)
    .accessibilityLabel("Hotbar \(model.hotbarStore.activeDisplayIndex): \(name)")
  }
}
