/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import DesignSystem
import SwiftUI

/// Shows the settings of an entity for the route `.entitySettings`. Add it to
/// `ShellModel.pageProviders`.
@MainActor
public final class ClusterSettingsPageProvider: ShellPageProvider {
  public let store: ClusterSettingsStore
  public let actions: ClusterSettingsActions
  /// The tabs of the page. Features and extensions add theirs here.
  public var tabs: [EntitySettingTab]

  public init(
    store: ClusterSettingsStore, actions: ClusterSettingsActions,
    tabs: [EntitySettingTab] = EntitySettingTab.kubernetesCluster
  ) {
    self.store = store
    self.actions = actions
    self.tabs = tabs
  }

  /// A provider for the shell, with the settings read and written through its sidecar.
  public convenience init(shell: ShellModel) {
    let store = ClusterSettingsStore()
    let actions = ClusterSettingsActions(
      store: store, environment: .live(shell: shell), notifications: shell.notifications)
    self.init(store: store, actions: actions)
  }

  public func content(for route: ShellRoute, model: ShellModel) -> AnyView? {
    guard case .entitySettings(let entityId, let tab) = route else { return nil }
    return AnyView(
      EntitySettingsView(
        model: model, entityId: entityId, tab: tab, tabs: tabs, actions: actions, store: store)
        // Another entity starts afresh: first tab, no typed text. Another requested tab does too.
        .id("\(entityId)/\(tab ?? "")"))
  }
}
