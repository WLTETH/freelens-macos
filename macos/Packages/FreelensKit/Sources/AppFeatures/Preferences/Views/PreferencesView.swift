/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import DesignSystem
import SwiftUI

/// The content of the Settings window: the tabs in a sidebar, as in the Electron app, and the page
/// of the selected tab. The sidebar is the system one, so it takes Liquid Glass; the pages are
/// plain grouped forms.
public struct PreferencesView: View {
  @Bindable var model: PreferencesModel

  public init(model: PreferencesModel) {
    self.model = model
  }

  public var body: some View {
    NavigationSplitView {
      List(selection: selection) {
        Section("Preferences") {
          ForEach(PreferenceTabID.general, id: \.id) { tab in
            Text(tab.label).tag(tab.id)
          }
        }
        Section("Extensions") {
          Text("Marketplace").tag(PreferenceTabID.marketplace)
          ForEach(model.extensionTabs.sorted { $0.orderNumber < $1.orderNumber }) { tab in
            Text(tab.label).tag(tab.id)
          }
        }
      }
      .navigationSplitViewColumnWidth(min: 160, ideal: 180, max: 260)
      .toolbar(removing: .sidebarToggle)
    } detail: {
      page
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .navigationTitle(title)
    }
    .frame(minWidth: 700, idealWidth: 780, minHeight: 500, idealHeight: 640)
    .notificationsOverlay(model.notifications)
    .confirmDialog(model.confirm)
  }

  private var selection: Binding<PreferenceTabID?> {
    Binding(get: { model.selectedTab }, set: { if let tab = $0 { model.selectedTab = tab } })
  }

  private var title: String {
    if let general = PreferenceTabID.general.first(where: { $0.id == model.selectedTab }) {
      return general.label
    }
    if model.selectedTab == .marketplace { return "Marketplace" }
    return model.extensionTabs.first { $0.id == model.selectedTab }?.label ?? "Preferences"
  }

  @ViewBuilder private var page: some View {
    switch model.loadState {
    case .connecting:
      ProgressView("Loading preferences")
    case .failed(let reason):
      ContentUnavailableView(
        "Preferences are not available", systemImage: "exclamationmark.triangle", description: Text(reason))
    case .loaded:
      switch model.selectedTab {
      case .app: ApplicationPreferencesPage(model: model)
      case .personalization: PersonalizationPreferencesPage(model: model)
      case .proxy: ProxyPreferencesPage(model: model)
      case .kubernetes: KubernetesPreferencesPage(model: model)
      case .editor: EditorPreferencesPage(model: model)
      case .terminal: TerminalPreferencesPage(model: model)
      case .marketplace: MarketplacePreferencesPage(model: model)
      default:
        if let tab = model.extensionTabs.first(where: { $0.id == model.selectedTab }),
          let content = model.extensionTabContent(tab)
        {
          content
        } else {
          ContentUnavailableView("No preferences found", systemImage: "gearshape")
        }
      }
    }
  }
}

/// A section of a preferences page: a title, the controls, and a hint below them.
struct PreferenceSection<Content: View>: View {
  let title: String
  var hint: String?
  @ViewBuilder let content: Content

  var body: some View {
    Section {
      content
    } header: {
      Text(title)
    } footer: {
      if let hint {
        Text(hint)
          .font(.callout)
          .foregroundStyle(.secondary)
          .fixedSize(horizontal: false, vertical: true)
      }
    }
  }
}

/// A page of the preferences: a grouped form that scrolls.
struct PreferencePage<Content: View>: View {
  @ViewBuilder let content: Content

  var body: some View {
    Form {
      content
    }
    .formStyle(.grouped)
  }
}

/// A text field that saves its text when the user leaves it or presses Return, as the fields of
/// the Electron app that save on blur.
struct CommittingTextField: View {
  let label: String
  var prompt: String?
  let value: String
  var isDisabled = false
  var validate: ((String) -> String?)?
  let commit: (String) -> Void

  @State private var draft = ""
  @FocusState private var isFocused: Bool

  var body: some View {
    VStack(alignment: .leading, spacing: 4) {
      TextField(label, text: $draft, prompt: prompt.map { Text($0) })
        .labelsHidden()
        .focused($isFocused)
        .disabled(isDisabled)
        .onSubmit { commit(draft) }
        .onChange(of: isFocused) { _, focused in
          if !focused, draft != value { commit(draft) }
        }
        .onChange(of: value, initial: true) { _, newValue in
          if !isFocused { draft = newValue }
        }
      if let message = validate?(draft) {
        Text(message)
          .font(.callout)
          .foregroundStyle(StatusTone.error.text)
      }
    }
  }
}
