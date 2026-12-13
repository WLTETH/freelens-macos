/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation

/// What a command gets when the palette asks if it is active and when it runs: the entity the
/// window shows, as `CommandContext` in
/// `packages/core/src/renderer/components/command-palette/registered-commands/commands.ts`.
public struct CommandContext {
  public var entity: CatalogEntitySummary

  public init(entity: CatalogEntitySummary) {
    self.entity = entity
  }
}

/// A command of the palette. The id is unique: when two commands have one id, the first wins.
public struct PaletteCommand: Identifiable {
  public var id: String
  public var title: @MainActor (CommandContext) -> String
  public var isActive: @MainActor (CommandContext) -> Bool
  public var action: @MainActor (CommandContext) -> Void

  public init(
    id: String, title: @escaping @MainActor (CommandContext) -> String,
    isActive: @escaping @MainActor (CommandContext) -> Bool = { _ in true },
    action: @escaping @MainActor (CommandContext) -> Void
  ) {
    self.id = id
    self.title = title
    self.isActive = isActive
    self.action = action
  }

  public init(
    id: String, title: String, isActive: @escaping @MainActor (CommandContext) -> Bool = { _ in true },
    action: @escaping @MainActor (CommandContext) -> Void
  ) {
    self.init(id: id, title: { _ in title }, isActive: isActive, action: action)
  }
}

/// A line of the list the palette shows.
public struct PaletteOption: Identifiable, Equatable, Sendable {
  public var id: String
  public var label: String

  public init(id: String, label: String) {
    self.id = id
    self.label = label
  }
}

public enum PaletteFilter {
  /// The options whose label contains the text, ignoring case, accents and the spaces around the
  /// text, as the search field of the Electron palette (react-select) matches.
  public static func options(_ options: [PaletteOption], matching text: String) -> [PaletteOption] {
    let needle = fold(text.trimmingCharacters(in: .whitespacesAndNewlines))
    guard !needle.isEmpty else { return options }
    return options.filter { fold($0.label).contains(needle) }
  }

  private static func fold(_ text: String) -> String {
    text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
  }
}
