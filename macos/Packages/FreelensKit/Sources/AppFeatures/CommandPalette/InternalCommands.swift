/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation

/// The commands of the core, and the commands the sidebar of a cluster derives, as
/// `internal-commands.injectable.tsx` and `sidebar-navigation-commands.injectable.ts` of the
/// Electron app register them.
@MainActor
enum InternalCommands {
  static func isKubernetesClusterActive(_ context: CommandContext) -> Bool {
    context.entity.kind == "KubernetesCluster"
  }

  static func commands(for palette: CommandPaletteModel, shell: ShellModel) -> [PaletteCommand] {
    [
      PaletteCommand(id: "app.showCatalog", title: "Catalog: Open") { _ in
        shell.navigator.navigate(to: .catalog())
      },
      PaletteCommand(id: "app.showPreferences", title: "Preferences: Open") { _ in
        shell.navigator.navigate(to: .preferences())
      },
      PaletteCommand(id: "app.showInstalledExtensions", title: "Extensions: Installed") { _ in
        shell.navigator.navigate(to: .extensions(tab: "installed"))
      },
      PaletteCommand(id: "app.showMarketplace", title: "Extensions: Marketplace") { _ in
        shell.navigator.navigate(to: .extensions(tab: "marketplace"))
      },
      PaletteCommand(id: "clusters.search", title: "Clusters: Search ...") { _ in
        palette.show(.clusters)
      },
      PaletteCommand(
        id: "entity.viewSettings", title: { "\($0.entity.kind)/\($0.entity.name): View Settings" },
        isActive: { palette.hasEntitySettings($0.entity) },
        action: { shell.navigator.navigate(to: .entitySettings(entityId: $0.entity.uid)) }),
      // The terminal belongs to the dock, which sets `openClusterTerminal`.
      PaletteCommand(
        id: "cluster.openTerminal", title: "Cluster: Open terminal",
        isActive: { isKubernetesClusterActive($0) && palette.openClusterTerminal != nil },
        action: { _ in palette.openClusterTerminal?() }),
      // No cluster gate: this shell belongs to no cluster.
      PaletteCommand(id: "app.openTerminal", title: "Terminal: Open") { _ in
        shell.navigator.navigate(to: .terminal)
      },
      PaletteCommand(id: "hotbar.switchHotbar", title: "Hotbar: Switch ...") { _ in palette.show(.hotbarSwitch) },
      PaletteCommand(id: "hotbar.addHotbar", title: "Hotbar: Add Hotbar ...") { _ in palette.show(.hotbarAdd) },
      PaletteCommand(id: "hotbar.removeHotbar", title: "Hotbar: Remove Hotbar ...") { _ in
        palette.show(.hotbarRemove)
      },
      PaletteCommand(id: "hotbar.renameHotbar", title: "Hotbar: Rename Hotbar ...") { _ in
        palette.show(.hotbarRename)
      },
    ]
  }

  /// One command per navigable leaf of the sidebar. A group is not a command; its title starts the
  /// title of the leaves below it, after a colon.
  static func navigationCommands(for registrations: [SidebarItemRegistration]) -> [PaletteCommand] {
    derive(SidebarTree.build(registrations), ancestors: [])
  }

  private static func derive(_ nodes: [SidebarNode], ancestors: [String]) -> [PaletteCommand] {
    nodes.flatMap { node -> [PaletteCommand] in
      // Titles of CRD groups embed zero-width spaces to allow line breaks.
      let titles = ancestors + [node.registration.title.replacingOccurrences(of: "\u{200B}", with: "")]
      if !node.children.isEmpty {
        return derive(node.children, ancestors: titles)
      }
      let action = node.registration.action
      let isVisible = node.isVisible
      return [
        PaletteCommand(
          id: "navigation.\(node.id)", title: titles.joined(separator: ": "),
          isActive: { isKubernetesClusterActive($0) && isVisible },
          action: { _ in action() })
      ]
    }
  }
}
