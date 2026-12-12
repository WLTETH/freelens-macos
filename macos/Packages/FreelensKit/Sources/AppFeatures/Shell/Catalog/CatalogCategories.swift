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

/// The icons of the catalog categories, which the hotbar shows as a small badge on each entity.
/// The built-in categories are there from the start; an extension adds its own.
public struct CatalogCategories: Sendable {
  /// The badge of an entity without a known category, as the bug icon of the Electron app.
  public static let unknownSymbol = "ladybug"
  /// The badge of a category whose icon is an SVG image.
  static let imageSymbol = "puzzlepiece.extension"

  private var symbols: [CatalogCategoryKey: String] = [
    .init(group: "entity.k8slens.dev", kind: "KubernetesCluster"): "helm",
    .init(group: "entity.k8slens.dev", kind: "General"): EntityAvatarStyle.symbol(forMaterial: "settings"),
    .init(group: "entity.k8slens.dev", kind: "WebLink"): EntityAvatarStyle.symbol(forMaterial: "public"),
  ]

  public init() {}

  /// Adds a category with the `icon` of its metadata: the name of a Material icon, or an SVG image.
  public mutating func add(_ key: CatalogCategoryKey, icon: String) {
    let isSvg = icon.trimmingPrefix(while: \.isWhitespace).hasPrefix("<")
    symbols[key] = isSvg ? Self.imageSymbol : EntityAvatarStyle.symbol(forMaterial: icon)
  }

  public mutating func remove(_ key: CatalogCategoryKey) {
    symbols[key] = nil
  }

  /// The SF Symbol of the category of `entity`.
  public func symbol(for entity: CatalogEntitySummary) -> String {
    symbols[CatalogCategoryKey(apiVersion: entity.apiVersion, kind: entity.kind)] ?? Self.unknownSymbol
  }
}
