/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import DesignSystem
import SwiftUI

/// The settings page of an entity: the tabs on the leading side, the page of the chosen tab, and
/// Close, which Escape also presses.
public struct EntitySettingsView: View {
  let model: ShellModel
  let entityId: String
  /// The tab to open on, until the user chooses another.
  let requestedTab: String?
  let tabs: [EntitySettingTab]
  let actions: ClusterSettingsActions
  let store: ClusterSettingsStore

  @State private var selection = EntitySettingTabSelection()

  public init(
    model: ShellModel, entityId: String, tab: String? = nil, tabs: [EntitySettingTab], actions: ClusterSettingsActions,
    store: ClusterSettingsStore
  ) {
    self.model = model
    self.entityId = entityId
    self.requestedTab = tab
    self.tabs = tabs
    self.actions = actions
    self.store = store
  }

  public var body: some View {
    if let entity = model.entities[entityId] {
      let applicable = tabs.filter { $0.applies(to: entity) }
      let groups = EntitySettingGroup.groups(of: applicable)
      let chosen = selection.resolve(for: entityId, requested: requestedTab, among: applicable)
      let current = applicable.first { $0.id == chosen }

      HStack(spacing: 0) {
        navigation(entity: entity, groups: groups, chosen: chosen)
          .frame(width: 220)
        Divider()
        detail(entity: entity, tab: current)
      }
      .toolbar {
        ToolbarItem(placement: .primaryAction) {
          Button("Close", systemImage: "xmark", action: close)
            .keyboardShortcut(.cancelAction)
            .help("Close (Esc)")
        }
      }
      .navigationTitle("\(entity.name) Settings")
      .task(id: model.connectionGeneration) {
        guard let messaging = model.messaging else {
          store.disconnect()
          return
        }
        await store.connect(to: messaging)
      }
    }
  }

  private func navigation(entity: CatalogEntitySummary, groups: [EntitySettingGroup], chosen: String?) -> some View {
    List(selection: Binding(get: { chosen }, set: { selection = EntitySettingTabSelection(entityId: entityId, tab: $0) })) {
      HStack(spacing: 10) {
        EntityAvatar(
          title: entity.name, shortName: entity.displayShortName, colorSeed: "\(entity.name)-\(entity.source ?? "")",
          size: 40, imageSrc: entity.iconSrc, material: entity.iconMaterial, background: entity.iconBackground)
        Text(entity.name).font(.headline).lineLimit(2)
      }
      .listRowSeparator(.hidden)
      .selectionDisabled()
      ForEach(groups) { group in
        Section(group.title) {
          ForEach(group.tabs) { tab in
            Text(tab.title).tag(tab.id).accessibilityIdentifier("\(tab.id)-tab")
          }
        }
      }
    }
    .listStyle(.sidebar)
  }

  @ViewBuilder
  private func detail(entity: CatalogEntitySummary, tab: EntitySettingTab?) -> some View {
    if let tab {
      VStack(alignment: .leading, spacing: 0) {
        Text(tab.title)
          .font(.title2.weight(.semibold))
          .accessibilityAddTraits(.isHeader)
          .padding([.horizontal, .top], 20)
        if store.isLoaded {
          tab.view(EntitySettingContext(entity: entity, actions: actions, store: store))
            // A page keeps its own typed text, so a new cluster or tab starts it afresh.
            .id("\(entity.uid)/\(tab.id)")
        } else {
          ProgressView().controlSize(.small).padding(20)
        }
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    } else {
      Text("No settings found for \(entity.apiVersion)/\(entity.kind)")
        .foregroundStyle(.secondary)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
  }

  /// Goes back, or to the catalog when there is nothing to go back to, as the Electron close
  /// button does.
  private func close() {
    if model.navigator.canGoBack {
      model.navigator.goBack()
    } else {
      model.navigator.navigate(to: .catalog())
    }
  }
}
