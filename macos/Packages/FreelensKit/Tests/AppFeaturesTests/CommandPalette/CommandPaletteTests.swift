/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Testing

@testable import AppFeatures

@MainActor
@Suite struct CommandPaletteTests {
  static let welcome = CatalogEntitySummary(
    uid: "welcome-page-entity", name: "Welcome", kind: "General", path: "/welcome")
  static let cluster = CatalogEntitySummary(uid: "c1", name: "dev", kind: "KubernetesCluster")

  static func shell(active: CatalogEntitySummary = welcome) -> ShellModel {
    let shell = ShellModel()
    shell.setEntities([welcome, cluster, .init(uid: "c2", name: "prod", kind: "KubernetesCluster", lastSeen: "2")])
    shell.setHotbarStore(
      HotbarStoreModel(hotbars: [Hotbar(id: "h1", name: "Default"), Hotbar(id: "h2", name: "Work")], activeHotbarId: "h1"))
    if active.isCluster { shell.navigator.navigate(to: .cluster(id: active.uid)) }
    shell.updateActiveEntity()
    return shell
  }

  @Test func opensOnlyWithAnActiveEntity() {
    let shell = ShellModel()
    shell.commandPalette.open()
    #expect(!shell.commandPalette.isOpen)
    let withEntity = Self.shell()
    withEntity.commandPalette.open()
    #expect(withEntity.commandPalette.mode == .commands)
  }

  @Test func clusterCommandsAreOffOutsideAClusterAndOnInside() {
    let outsideShell = Self.shell()
    let outside = outsideShell.commandPalette.activeCommands.map(\.id)
    #expect(outside.contains("app.showCatalog"))
    #expect(outside.contains("app.openTerminal"))
    #expect(!outside.contains("cluster.openTerminal"))
    #expect(!outside.contains("entity.viewSettings"))

    let shell = Self.shell(active: Self.cluster)
    shell.commandPalette.openClusterTerminal = {}
    let inside = shell.commandPalette.activeCommands.map(\.id)
    shell.commandPalette.open()
    #expect(inside.contains("cluster.openTerminal"))
    #expect(inside.contains("entity.viewSettings"))
    let title = shell.commandPalette.options.first { $0.id == "entity.viewSettings" }?.label
    #expect(title == "KubernetesCluster/dev: View Settings")
  }

  @Test func choosingACommandClosesAndRuns() {
    let shell = Self.shell()
    shell.commandPalette.open()
    shell.commandPalette.choose(PaletteOption(id: "app.showMarketplace", label: ""))
    #expect(!shell.commandPalette.isOpen)
    #expect(shell.navigator.current == .extensions(tab: "marketplace"))
  }

  @Test func theFirstCommandWithAnIdWins() {
    let shell = Self.shell()
    var ran = ""
    shell.commandPalette.extensionCommands = [
      PaletteCommand(id: "app.showCatalog", title: "Mine") { _ in ran = "extension" },
      PaletteCommand(id: "ext.one", title: "One") { _ in ran = "one" },
    ]
    shell.commandPalette.open()
    let titles = shell.commandPalette.options.map(\.label)
    #expect(titles.filter { $0 == "Catalog: Open" }.count == 1)
    #expect(!titles.contains("Mine"))
    shell.commandPalette.open()
    shell.commandPalette.choose(PaletteOption(id: "ext.one", label: ""))
    #expect(ran == "one")
  }

  @Test func derivesNavigationCommandsFromTheSidebar() {
    let shell = Self.shell(active: Self.cluster)
    var opened: [String] = []
    shell.clusterSidebarItems = [
      .init(id: "workloads", title: "Workloads") {},
      .init(id: "pods", parentId: "workloads", title: "Pods") { opened.append("pods") },
      .init(id: "crd", title: "A\u{200B}pps") {},
      .init(id: "hidden", parentId: "crd", title: "Hidden", isVisible: false) {},
    ]
    shell.commandPalette.open()
    let options = shell.commandPalette.options.filter { $0.id.hasPrefix("navigation.") }
    #expect(options == [PaletteOption(id: "navigation.pods", label: "Workloads: Pods")])
    shell.commandPalette.choose(options[0])
    #expect(opened == ["pods"])
  }

  @Test func filtersIgnoringCaseAndAccents() {
    let all = [PaletteOption(id: "1", label: "Catalog: Open"), PaletteOption(id: "2", label: "Café")]
    #expect(PaletteFilter.options(all, matching: "  OPEN ").map(\.id) == ["1"])
    #expect(PaletteFilter.options(all, matching: "cafe").map(\.id) == ["2"])
    #expect(PaletteFilter.options(all, matching: "").count == 2)
  }

  @Test func searchesClustersNewestSeenFirst() {
    let shell = Self.shell()
    shell.commandPalette.show(.clusters)
    #expect(shell.commandPalette.options.map(\.label) == ["Cluster: prod", "Cluster: dev"])
    shell.commandPalette.choose(shell.commandPalette.options[0])
    #expect(shell.navigator.current == .cluster(id: "c2"))
    #expect(!shell.commandPalette.isOpen)
  }

  @Test func hotbarSwitchListsActionsAndSwitches() {
    let shell = Self.shell()
    let palette = shell.commandPalette
    palette.show(.hotbarSwitch)
    #expect(
      palette.options.map(\.label) == ["1: Default", "2: Work", "Add hotbar ...", "Remove hotbar ...", "Rename hotbar ..."])
    palette.choose(palette.options[1])
    #expect(shell.hotbarStore.activeHotbarId == "h2")
    #expect(!palette.isOpen)
    shell.openHotbarSwitcher?()
    #expect(palette.mode == .hotbarSwitch)
  }

  @Test func addsAndRenamesAHotbarFromTypedText() {
    let shell = Self.shell()
    let palette = shell.commandPalette
    palette.show(.hotbarAdd)
    palette.query = "   "
    palette.submit()
    #expect(palette.isOpen)
    palette.query = "New"
    palette.submit()
    #expect(shell.hotbarStore.hotbars.map(\.name) == ["Default", "Work", "New"])
    #expect(shell.hotbarStore.active?.name == "New")
    #expect(!palette.isOpen)

    palette.show(.hotbarRename)
    palette.choose(palette.options[1])
    #expect(palette.mode == .hotbarRenameName(id: "h2"))
    #expect(palette.query == "Work")
    palette.query = "  Job "
    palette.submit()
    #expect(shell.hotbarStore.hotbars[1].name == "Job")
  }

  @Test func refusesANameAnotherHotbarHas() {
    let shell = Self.shell()
    let palette = shell.commandPalette
    palette.show(.hotbarAdd)
    palette.query = "Work"
    #expect(palette.nameError == "Hotbar with this name already exists")
    palette.submit()
    #expect(palette.isOpen)
    #expect(shell.hotbarStore.hotbars.count == 2)
    // Add compares the text as typed.
    palette.query = "Work "
    #expect(palette.nameError == nil)

    palette.show(.hotbarRenameName(id: "h1"))
    palette.query = " Work "
    #expect(palette.nameError == "Hotbar with this name already exists")
    palette.submit()
    #expect(palette.isOpen)
    #expect(shell.hotbarStore.hotbars[0].name == "Default")
  }

  @Test func removingTheLastHotbarFails() throws {
    let shell = Self.shell()
    try shell.removeHotbar(id: "h1")
    #expect(shell.hotbarStore.activeHotbarId == "h2")
    #expect(throws: ShellModel.HotbarRemovalError.self) { try shell.removeHotbar(id: "h2") }
  }

  @Test func removingAHotbarAsksFirst() async {
    let shell = Self.shell()
    let palette = shell.commandPalette
    palette.show(.hotbarRemove)
    palette.choose(palette.options[0])
    #expect(shell.hotbarStore.hotbars.count == 2)
    #expect(palette.confirmations.request?.labelOk == "Remove Hotbar")
    await palette.confirmations.confirmRequest()
    #expect(shell.hotbarStore.hotbars.map(\.id) == ["h2"])
    #expect(shell.hotbarStore.activeHotbarId == "h2")
  }

  @Test func movesTheHighlightAround() {
    let shell = Self.shell()
    let palette = shell.commandPalette
    palette.show(.hotbarSwitch)
    palette.moveHighlight(by: -1)
    #expect(palette.highlightedIndex == palette.options.count - 1)
    palette.moveHighlight(by: 1)
    #expect(palette.highlightedIndex == 0)
  }
}
