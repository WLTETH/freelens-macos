/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import DesignSystem
import SwiftUI

/// The details of an entity: its icon, which opens it, its name, kind, source, status and labels,
/// then the sections of its kind. The toolbar has the actions of its context menu that have an
/// icon, and Add to Hotbar or Remove from Hotbar.
struct CatalogEntityDetailsView: View {
  let feature: CatalogFeature
  let entity: CatalogEntitySummary
  /// A click on a label searches for it and closes the details.
  let onLabel: (String) -> Void

  var body: some View {
    DetailPanel(title: "\(entity.kind): \(entity.name)", actions: actions) {
      feature.detailsEntityId = nil
    } content: {
      HStack(alignment: .top, spacing: 20) {
        VStack(spacing: 8) {
          Button {
            feature.run(entity)
          } label: {
            EntityAvatar(
              title: entity.name, shortName: entity.displayShortName, colorSeed: "\(entity.name)-\(entity.sourceText)",
              size: 128, imageSrc: entity.iconSrc, material: entity.iconMaterial, background: entity.iconBackground)
          }
          .buttonStyle(.plain)
          .accessibilityLabel("Open \(entity.name)")
          if entity.isEnabled {
            Text("Click to open")
              .font(.callout)
              .foregroundStyle(.secondary)
              .accessibilityHidden(true)
          }
        }
        VStack(alignment: .leading, spacing: 0) {
          DetailRow("Name", value: entity.name)
          DetailRow("Kind", value: entity.kind)
          DetailRow("Source", value: entity.sourceText)
          DetailRow("Status", value: entity.phase)
          DetailRow("Labels") {
            FlowLayout(spacing: 4) {
              ForEach(entity.labelTexts, id: \.self) { label in
                Button {
                  onLabel(label)
                } label: {
                  Badge(label, size: .small, isExpandable: false)
                }
                .buttonStyle(.plain)
                .help("Search for \(label)")
              }
            }
          }
        }
        .frame(maxWidth: .infinity)
      }
      .padding(.bottom, 16)
      ForEach(Array(feature.registry.detailItems(for: entity).enumerated()), id: \.offset) { _, item in
        item.content(entity)
          .padding(.bottom, 16)
      }
    }
  }

  /// `CatalogEntityDrawerMenu`: nothing when the entity has no context menu items or cannot be
  /// opened, else the items with an icon and the hotbar toggle.
  private var actions: [ObjectMenuItem] {
    let items = feature.normalizedMenuItems(for: entity)
    guard !items.isEmpty, entity.isEnabled else { return [] }
    let withIcons = items.enumerated().compactMap { index, item -> ObjectMenuItem? in
      guard let icon = item.icon else { return nil }
      return ObjectMenuItem(
        id: "detail-\(index)-\(item.title)", title: item.title, systemImage: MaterialSymbol.symbol(for: icon),
        role: icon == "delete" ? .destructive : nil, action: item.action)
    }
    return withIcons + [feature.shell.hotbarToggleItem(for: entity)]
  }
}
