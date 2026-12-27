/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation
import SidecarClient
import Testing

@testable import AppFeatures

@MainActor
@Suite struct PreferencesModelTests {
  let messaging = FakeMessaging()

  func connectedModel(store: JSONValue) async -> PreferencesModel {
    messaging.answer(
      "core-persistent-storage-state lens-user-store", with: ["callWasSuccessful": true, "response": store])
    let model = PreferencesModel(defaults: testDefaults)
    await model.connect(to: messaging)
    return model
  }

  var sentStores: [JSONValue] {
    messaging.sent.filter { $0.channel == "store-sync-main:core:lens-user-store" }.map(\.payload)
  }

  @Test func loadsTheStoreOfMain() async {
    let model = await connectedModel(store: ["preferences": ["theme": "ayu", "zoom": 80]])
    #expect(model.loadState == .loaded)
    #expect(model.preferences.theme == "ayu")
    #expect(model.preferences.zoom == 80)
  }

  @Test func aChangeSendsTheWholeStoreWithWhatTheAppDoesNotShow() async {
    let model = await connectedModel(
      store: [
        "preferences": ["hiddenTableColumns": [["pods", ["age"]]], "persistentSearch": true, "zoom": 80],
        "__internal__": ["migrations": ["version": "1"]],
      ])
    model.change(.zoom(100))
    model.change(.hotbarAutoHide(true))
    await model.flush()

    #expect(model.preferences.zoom == 100)
    #expect(model.preferences.hotbarAutoHide)
    #expect(
      sentStores.last
        == [
          "preferences": ["hiddenTableColumns": [["pods", ["age"]]], "persistentSearch": true, "hotbarAutoHide": true],
          "__internal__": ["migrations": ["version": "1"]],
        ])
    #expect(sentStores.count == 2)
  }

  @Test func theAnswerToAnOlderChangeDoesNotUndoANewerOne() async {
    let model = await connectedModel(store: ["preferences": [:]])
    model.change(.zoom(110))
    model.change(.zoom(125))
    await model.flush()
    let channel = "store-sync-renderer:core:lens-user-store"
    messaging.push(["preferences": ["zoom": 110]], on: channel)
    messaging.push(["preferences": ["showTrayIcon": false]], on: channel)
    await waitUntil { model.preferences.showTrayIcon == false }
    // A store the app did not send replaces what it has.
    #expect(model.preferences.zoom == 100)

    model.change(.zoom(150))
    model.change(.zoom(175))
    messaging.push(["preferences": ["showTrayIcon": false, "zoom": 150]], on: channel)
    messaging.push(["preferences": ["showTrayIcon": false, "zoom": 175]], on: channel)
    await waitUntil { model.store == ["preferences": ["showTrayIcon": false, "zoom": 175]] }
    #expect(model.preferences.zoom == 175)
  }

  @Test func followsTheChangesOfMain() async {
    let model = await connectedModel(store: ["preferences": [:]])
    messaging.push(["preferences": ["showTrayIcon": false]], on: "store-sync-renderer:core:lens-user-store")
    await waitUntil { model.preferences.showTrayIcon == false }
    #expect(model.preferences.showTrayIcon == false)
  }

  @Test func changesNothingBeforeTheStoreLoads() async {
    let model = PreferencesModel(defaults: testDefaults)
    model.change(.zoom(150))
    await model.flush()
    #expect(model.preferences.zoom == 100)
    #expect(sentStores.isEmpty)
  }

  @Test func reportsOpenAtLoginOnLoadAndOnChange() async {
    messaging.answer(
      "core-persistent-storage-state lens-user-store",
      with: ["callWasSuccessful": true, "response": ["preferences": ["openAtLogin": true]]])
    let model = PreferencesModel(defaults: testDefaults)
    var reported: [Bool] = []
    model.onOpenAtLoginChange = { reported.append($0) }
    await model.connect(to: messaging)
    model.change(.openAtLogin(false))
    model.change(.zoom(110))
    #expect(reported == [true, false])
  }

  @Test func loadsImportedThemesAndFollowsThem() async {
    messaging.answer(
      "initial-imported-themes ",
      with: ["themes": [["theme": ["metadata": ["name": "mine"], "spec": ["displayName": "Mine", "dark": [:]]]]]])
    let model = await connectedModel(store: ["preferences": [:]])
    await waitUntil { model.themes.themes.contains { $0.name == "mine" } }
    #expect(model.themes.themes.last?.name == "mine")

    messaging.push(["themes": [], "invalidFiles": []], on: "imported-themes-update")
    await waitUntil { !model.themes.themes.contains { $0.name == "mine" } }
    #expect(model.themes.themes.count == 8)
  }

  @Test func aStoreThatDoesNotLoadSaysSo() async {
    let model = PreferencesModel(defaults: testDefaults)
    await model.connect(to: messaging)
    if case .failed = model.loadState {} else {
      Issue.record("The state is \(model.loadState), not failed")
    }
  }

  @Test func kubeconfigSyncsWriteTheirKinds() async {
    let model = await connectedModel(store: ["preferences": [:]])
    messaging.answer("path-kind /Users/u/.kube", with: ["kind": "directory"])
    messaging.answer("path-kind /tmp/config", with: ["kind": "file"])
    await model.kubeconfigSyncs.load()
    #expect(model.kubeconfigSyncs.entries == [.init(filePath: "/Users/u/.kube", kind: .folder)])

    await model.kubeconfigSyncs.add(["/tmp/config"])
    await model.flush()
    #expect(
      sentStores.last?["preferences"]?["syncKubeconfigEntries"]
        == [["filePath": "/Users/u/.kube", "type": "folder"], ["filePath": "/tmp/config", "type": "file"]])

    model.kubeconfigSyncs.remove("/tmp/config")
    await model.flush()
    #expect(sentStores.last?["preferences"]?["syncKubeconfigEntries"] == nil)
  }

  @Test func helmRepositoriesListAddAndFail() async {
    let model = await connectedModel(store: ["preferences": [:]])
    messaging.answer(
      "get-helm-active-list-repositories ",
      with: ["callWasSuccessful": true, "response": [["name": "bitnami", "url": "https://b", "cacheFilePath": "/c"]]])
    await model.helm.loadActive()
    #expect(model.helm.active.map(\.name) == ["bitnami"])
    #expect(model.helm.errorMessage == nil)

    messaging.answer(
      "get-helm-active-list-repositories ", with: ["callWasSuccessful": false, "error": "helm is missing"])
    await model.helm.loadActive()
    #expect(model.helm.errorMessage == "helm is missing")
    #expect(model.helm.active.isEmpty)
  }

  @Test func theAppTakesTheFocusBackAfterAThemeDialog() async {
    let model = await connectedModel(store: ["preferences": [:]])
    var closed = 0
    model.onDialogClosed = { closed += 1 }

    messaging.answer("export-theme ayu", with: ["status": "exported", "filePath": "/tmp/ayu.yaml"])
    await model.exportTheme("ayu")
    #expect(closed == 1)

    // A request main does not answer still gives the focus back.
    _ = try? await model.importTheme(["action": "browse"])
    #expect(closed == 2)
  }

  @Test func shellLookup() async {
    let model = await connectedModel(store: ["preferences": [:]])
    messaging.answer("look-up-terminal-shell fish", with: ["shell": "fish", "path": "/opt/fish"])
    #expect(await model.lookUpShell("fish") == TerminalShellLookup(shell: "fish", path: "/opt/fish"))
  }
}
