/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import DesignSystem
import Foundation
import Observation

/// The command palette: a search field over a list, opened with Shift+Cmd+P. It holds the commands
/// of the core, of the sidebar of the cluster and of extensions, and the lists the hotbar and
/// cluster commands open (`packages/core/src/renderer/components/command-palette/`).
@MainActor
@Observable
public final class CommandPaletteModel {
  /// What the palette shows. Each mode is one of the components the Electron palette opens.
  public enum Mode: Hashable, Sendable {
    case commands
    case clusters
    case hotbarSwitch
    case hotbarAdd
    case hotbarRemove
    case hotbarRename
    /// The name field after a hotbar is chosen to rename.
    case hotbarRenameName(id: String)

    /// Whether the palette asks for a text instead of a choice.
    public var isTextInput: Bool {
      switch self {
      case .hotbarAdd, .hotbarRenameName: true
      default: false
      }
    }

    public var placeholder: String {
      switch self {
      case .commands: "Type a command or search…"
      case .clusters: "Search clusters by name ..."
      case .hotbarSwitch: "Switch to hotbar"
      case .hotbarAdd: "Hotbar name"
      case .hotbarRemove: "Remove hotbar"
      case .hotbarRename: "Rename hotbar"
      case .hotbarRenameName: "New hotbar name"
      }
    }
  }

  /// The mode that is open, or `nil` while the palette is closed.
  public private(set) var mode: Mode?
  /// The text of the search field, or the name that is typed.
  public var query = ""
  /// The place of the highlighted line among the visible options.
  public var highlightedIndex = 0
  /// The commands that extensions register (`commands` of `LensRendererExtension`).
  public var extensionCommands: [PaletteCommand] = []
  /// Shows the questions of the palette, such as the one before a hotbar is removed.
  public private(set) var confirmations = ConfirmPresenter()

  /// Whether the entity has settings, for View Settings. The cluster settings of the core
  /// belong to every cluster; the page of settings sets a stricter test.
  @ObservationIgnored public var hasEntitySettings: @MainActor (CatalogEntitySummary) -> Bool = { $0.isCluster }
  /// Opens a terminal tab in the dock of the cluster. `nil` while the dock is not there, which
  /// leaves the command out.
  @ObservationIgnored public var openClusterTerminal: (@MainActor () -> Void)?

  @ObservationIgnored private weak var shell: ShellModel?

  public init() {}

  /// Ties the palette to the shell, whose entities, pages and hotbars it uses.
  func attach(to shell: ShellModel) {
    self.shell = shell
    confirmations = ConfirmPresenter(notifications: shell.notifications)
    shell.openHotbarSwitcher = { [weak self] in self?.show(.hotbarSwitch) }
  }

  public var isOpen: Bool { mode != nil }

  // MARK: Opening and closing

  /// Opens the list of commands. Like the Electron palette, it shows nothing while the window has
  /// no active entity, since a command needs one.
  public func open() {
    guard activeEntity != nil else { return }
    show(.commands)
  }

  public func show(_ mode: Mode) {
    self.mode = mode
    highlightedIndex = 0
    if case .hotbarRenameName(let id) = mode {
      query = shell?.hotbarStore.hotbars.first { $0.id == id }?.name ?? ""
    } else {
      query = ""
    }
  }

  public func close() {
    mode = nil
  }

  // MARK: Commands

  var activeEntity: CatalogEntitySummary? {
    shell?.activeEntityId.flatMap { shell?.entities[$0] }
  }

  /// All commands: those of the core, then of extensions, then of the sidebar. The first command
  /// with an id wins.
  public var commands: [PaletteCommand] {
    guard let shell else { return [] }
    let all =
      InternalCommands.commands(for: self, shell: shell) + extensionCommands
      + InternalCommands.navigationCommands(for: shell.clusterSidebarItems)
    var seen = Set<String>()
    return all.filter { seen.insert($0.id).inserted }
  }

  /// The commands that are active for the entity of the window.
  public var activeCommands: [PaletteCommand] {
    guard let entity = activeEntity else { return [] }
    let context = CommandContext(entity: entity)
    return commands.filter { $0.isActive(context) }
  }

  // MARK: Options

  /// The lines of the list before the search text filters them.
  public var options: [PaletteOption] {
    guard let mode, let shell else { return [] }
    switch mode {
    case .commands:
      guard let entity = activeEntity else { return [] }
      let context = CommandContext(entity: entity)
      return activeCommands.map { PaletteOption(id: $0.id, label: $0.title(context)) }
    case .clusters:
      return shell.entities.values.filter(\.isCluster).sorted(by: Self.lastSeenFirst).map {
        PaletteOption(id: $0.uid, label: "Cluster: \($0.name)")
      }
    case .hotbarSwitch:
      let hotbars = shell.hotbarStore.hotbars
      var result = hotbars.map { PaletteOption(id: $0.id, label: shell.hotbarLabel($0)) }
      result.append(PaletteOption(id: Self.addAction, label: "Add hotbar ..."))
      if hotbars.count > 1 {
        result.append(PaletteOption(id: Self.removeAction, label: "Remove hotbar ..."))
      }
      result.append(PaletteOption(id: Self.renameAction, label: "Rename hotbar ..."))
      return result
    case .hotbarRemove, .hotbarRename:
      return shell.hotbarStore.hotbars.map { PaletteOption(id: $0.id, label: shell.hotbarLabel($0)) }
    case .hotbarAdd, .hotbarRenameName:
      return []
    }
  }

  /// The lines the list shows: the options that match the search text.
  public var visibleOptions: [PaletteOption] {
    PaletteFilter.options(options, matching: query)
  }

  public func moveHighlight(by step: Int) {
    let count = visibleOptions.count
    guard count > 0 else { return }
    highlightedIndex = ((min(highlightedIndex, count - 1) + step) % count + count) % count
  }

  /// A newer last-seen time first; an entity without one last.
  private static func lastSeenFirst(_ left: CatalogEntitySummary, _ right: CatalogEntitySummary) -> Bool {
    switch (left.lastSeen ?? "", right.lastSeen ?? "") {
    case ("", ""): left.uid < right.uid
    case ("", _): false
    case (_, ""): true
    case let (a, b): a == b ? left.uid < right.uid : a.localizedCompare(b) == .orderedDescending
    }
  }

  static let addAction = "action:hotbar-add"
  static let removeAction = "action:hotbar-remove"
  static let renameAction = "action:hotbar-rename"

  // MARK: Choosing

  /// Runs the highlighted option, or confirms the typed name. Return does this.
  public func submit() {
    guard let mode else { return }
    if mode.isTextInput {
      submitName()
      return
    }
    let visible = visibleOptions
    guard !visible.isEmpty else { return }
    choose(visible[min(highlightedIndex, visible.count - 1)])
  }

  public func choose(_ option: PaletteOption) {
    guard let mode, let shell else { return }
    switch mode {
    case .commands:
      guard let entity = activeEntity, let command = activeCommands.first(where: { $0.id == option.id }) else {
        return
      }
      close()
      command.action(CommandContext(entity: entity))
    case .clusters:
      guard let entity = shell.entities[option.id] else { return }
      close()
      shell.run(entity)
    case .hotbarSwitch:
      switch option.id {
      case Self.addAction: show(.hotbarAdd)
      case Self.removeAction: show(.hotbarRemove)
      case Self.renameAction: show(.hotbarRename)
      default:
        shell.setActiveHotbar(id: option.id)
        close()
      }
    case .hotbarRemove:
      guard let hotbar = shell.hotbarStore.hotbars.first(where: { $0.id == option.id }) else { return }
      close()
      confirmRemoval(of: hotbar, in: shell)
    case .hotbarRename:
      show(.hotbarRenameName(id: option.id))
    case .hotbarAdd, .hotbarRenameName:
      break
    }
  }

  /// The message under the name field while another hotbar has the typed name. Add compares the
  /// text as typed and Rename the trimmed text, as `uniqueHotbarNameInjectable` does.
  public var nameError: String? {
    guard let mode, let shell else { return nil }
    let name: String
    switch mode {
    case .hotbarAdd: name = query
    case .hotbarRenameName: name = query.trimmingCharacters(in: .whitespacesAndNewlines)
    default: return nil
    }
    return shell.hotbarStore.hotbars.contains { $0.name == name } ? "Hotbar with this name already exists" : nil
  }

  /// Adds the hotbar, or renames the chosen one, with the text typed. An empty name does nothing.
  public func submitName() {
    guard let mode, let shell, !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
      nameError == nil
    else { return }
    switch mode {
    case .hotbarAdd:
      shell.addHotbar(name: query, setActive: true)
      close()
    case .hotbarRenameName(let id):
      shell.renameHotbar(id: id, to: query.trimmingCharacters(in: .whitespacesAndNewlines))
      close()
    default:
      break
    }
  }

  private func confirmRemoval(of hotbar: Hotbar, in shell: ShellModel) {
    var message = AttributedString("Are you sure you want remove hotbar ")
    var name = AttributedString(hotbar.name)
    name.inlinePresentationIntent = .stronglyEmphasized
    message += name
    message += AttributedString("?")
    confirmations.open(
      ConfirmRequest(
        message: message, labelOk: "Remove Hotbar", okRole: .destructive,
        ok: { [weak shell] in try shell?.removeHotbar(id: hotbar.id) }))
  }
}
