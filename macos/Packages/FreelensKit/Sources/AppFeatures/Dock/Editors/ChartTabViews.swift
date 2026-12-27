/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import SidecarClient
import SwiftUI

/// The tab of the install of a chart. What the user chose and typed is kept in `install_charts`,
/// as the Electron app keeps it.
struct InstallChartTabView: View {
  let tab: DockTab
  let context: DockContext
  let sessions: EditorSessions
  @State private var isMissing = false

  var body: some View {
    Group {
      if let model = sessions.installs[tab.id]?.model {
        HelmInstallView(model: model)
          .onChange(of: InstallChartData(model), initial: true) { _, data in
            EditorTabs.store(data, tabId: tab.id, context: context)
          }
      } else if isMissing {
        ContentUnavailableView("This install cannot be restored.", systemImage: "questionmark.circle")
      } else {
        ProgressView().controlSize(.small)
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .task(id: context.resources?.messaging != nil) {
      isMissing = await !EditorTabs.restoreInstall(tab.id, context: context, sessions: sessions)
    }
  }
}

/// The entry of a tab in `install_charts` (`IChartInstallData`).
struct InstallChartData: Equatable {
  var name: String
  var repo: String
  var version: String
  var namespace: String
  var releaseName: String
  var forceConflicts: Bool
  var values: String?

  @MainActor init(_ model: HelmInstallModel) {
    name = model.chart.name
    repo = model.chart.repo
    version = model.version
    namespace = model.namespace
    releaseName = model.releaseName
    forceConflicts = model.forceConflicts
    // Until the values load, those of an earlier run are still the ones to keep.
    values = model.hasLoadedValues ? model.values : model.restoredValues
  }

  var stored: JSONValue {
    var members: [String: JSONValue] = [
      "name": .string(name), "repo": .string(repo), "version": .string(version), "namespace": .string(namespace),
      "releaseName": .string(releaseName), "forceConflicts": .bool(forceConflicts),
    ]
    if let values { members["values"] = .string(values) }
    return .object(members)
  }
}

/// The tab of the upgrade of a release.
struct UpgradeChartTabView: View {
  let tab: DockTab
  let context: DockContext
  let sessions: EditorSessions
  @State private var problem: String?

  var body: some View {
    Group {
      if let model = sessions.upgrades[tab.id]?.model {
        HelmUpgradeView(model: model)
      } else if let problem {
        ContentUnavailableView(
          "Release not found", systemImage: "questionmark.circle", description: Text(problem))
      } else {
        ProgressView().controlSize(.small)
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .task(id: context.resources?.messaging != nil) {
      problem = await EditorTabs.restoreUpgrade(tab.id, context: context, sessions: sessions)
    }
  }
}
