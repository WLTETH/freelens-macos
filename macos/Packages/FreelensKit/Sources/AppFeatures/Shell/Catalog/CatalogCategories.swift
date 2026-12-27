/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

/// The group and the kind that make a catalog category, as `getCategoryForEntity` matches an entity
/// to its category: the group of the `apiVersion` of the entity, and its `kind`.
public struct CatalogCategoryKey: Hashable, Sendable {
  public var group: String
  public var kind: String

  public init(group: String, kind: String) {
    self.group = group
    self.kind = kind
  }

  /// The key of an entity with `apiVersion` such as `entity.k8slens.dev/v1alpha1`.
  public init(apiVersion: String, kind: String) {
    let group = apiVersion.split(separator: "/", maxSplits: 1).first.map(String.init) ?? apiVersion
    self.init(group: group, kind: kind)
  }
}

/// The icon of a catalog category: an SF Symbol, or the SVG image the category gives.
public enum CatalogCategoryIcon: Hashable, Sendable {
  case symbol(String)
  case svg(String)

  /// The icon of the `icon` of the metadata of a category: an SVG image when the text starts with
  /// `<`, else the name of a Material icon.
  public init(metadataIcon icon: String) {
    if icon.trimmingPrefix(while: \.isWhitespace).hasPrefix("<") {
      self = .svg(icon)
    } else {
      self = .symbol(EntityAvatarStyle.symbol(forMaterial: icon))
    }
  }
}

/// The icons of the catalog categories, which the hotbar shows as a small badge on each entity.
/// The built-in categories are there from the start; an extension adds its own.
public struct CatalogCategories: Sendable {
  /// The badge of an entity without a known category, as the bug icon of the Electron app.
  public static let unknownSymbol = "ladybug"

  private var icons: [CatalogCategoryKey: CatalogCategoryIcon] = [
    .init(group: "entity.k8slens.dev", kind: "KubernetesCluster"): .symbol("helm"),
    .init(group: "entity.k8slens.dev", kind: "General"): .symbol(EntityAvatarStyle.symbol(forMaterial: "settings")),
    .init(group: "entity.k8slens.dev", kind: "WebLink"): .symbol(EntityAvatarStyle.symbol(forMaterial: "public")),
  ]

  public init() {}

  /// Adds a category with the `icon` of its metadata: the name of a Material icon, or an SVG image.
  public mutating func add(_ key: CatalogCategoryKey, icon: String) {
    icons[key] = CatalogCategoryIcon(metadataIcon: icon)
  }

  /// Adds a category with an icon the caller has resolved.
  public mutating func add(_ key: CatalogCategoryKey, icon: CatalogCategoryIcon) {
    icons[key] = icon
  }

  public mutating func remove(_ key: CatalogCategoryKey) {
    icons[key] = nil
  }

  /// The icon of the category of `entity`.
  public func icon(for entity: CatalogEntitySummary) -> CatalogCategoryIcon {
    icons[CatalogCategoryKey(apiVersion: entity.apiVersion, kind: entity.kind)] ?? .symbol(Self.unknownSymbol)
  }

  /// The SF Symbol of the category of `entity`, or `nil` when its icon is an SVG image.
  public func symbol(for entity: CatalogEntitySummary) -> String? {
    if case .symbol(let name) = icon(for: entity) { name } else { nil }
  }
}
