/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import SwiftUI

/// What a page of the settings of an entity gets.
@MainActor
public struct EntitySettingContext {
  public let entity: CatalogEntitySummary
  public let actions: ClusterSettingsActions
  public let store: ClusterSettingsStore
}

/// A tab of the settings of an entity (`RegisteredEntitySetting`). A feature, or an extension,
/// adds one with `ClusterSettingsPageProvider.tabs`.
public struct EntitySettingTab: Identifiable {
  public let id: String
  public let title: String
  public let group: String
  public let orderNumber: Int
  public let apiVersions: Set<String>
  public let kind: String
  /// The source an entity has to come from, or `nil` for any.
  public let source: String?
  let view: @MainActor (EntitySettingContext) -> AnyView

  public init(
    id: String, title: String, group: String = "Settings", orderNumber: Int, apiVersions: Set<String>, kind: String,
    source: String? = nil, view: @escaping @MainActor (EntitySettingContext) -> AnyView
  ) {
    self.id = id
    self.title = title
    self.group = group
    self.orderNumber = orderNumber
    self.apiVersions = apiVersions
    self.kind = kind
    self.source = source
    self.view = view
  }

  func applies(to entity: CatalogEntitySummary) -> Bool {
    apiVersions.contains(entity.apiVersion) && kind == entity.kind && (source == nil || source == entity.source)
  }

  /// The tabs of a cluster, in the order of their numbers.
  public static var kubernetesCluster: [EntitySettingTab] {
    let versions: Set<String> = ["entity.k8slens.dev/v1alpha1"]
    func tab(
      _ id: String, _ title: String, _ order: Int, source: String? = nil,
      _ view: @escaping @MainActor (EntitySettingContext) -> AnyView
    ) -> EntitySettingTab {
      EntitySettingTab(
        id: id, title: title, orderNumber: order, apiVersions: versions, kind: "KubernetesCluster", source: source,
        view: view)
    }
    return [
      tab("general", "General", 0, source: "local") { AnyView(GeneralSettingsView(context: $0)) },
      tab("proxy", "Proxy", 10) { AnyView(ProxySettingsView(context: $0)) },
      tab("kubernetes", "Kubernetes", 15) { AnyView(KubernetesSettingsView(context: $0)) },
      tab("terminal", "Terminal", 20) { AnyView(TerminalSettingsView(context: $0)) },
      tab("namespace", "Namespace", 30) { AnyView(NamespaceSettingsView(context: $0)) },
      tab("metrics", "Metrics", 40) { AnyView(MetricsSettingsView(context: $0)) },
      tab("node-shell", "Node Shell and Debug", 45) { AnyView(NodeShellSettingsView(context: $0)) },
    ]
  }
}

/// A group of tabs in the navigation of the page.
struct EntitySettingGroup: Identifiable {
  let title: String
  let tabs: [EntitySettingTab]
  var id: String { title }

  /// The groups of the tabs that apply to an entity, as `getSettingGroups` makes them: "Settings"
  /// first, "Extensions" last, the others by name between them; the tabs by order number.
  static func groups(of tabs: [EntitySettingTab]) -> [EntitySettingGroup] {
    let titles = Set(tabs.map(\.group)).sorted { left, right in
      if left == "Settings" { return true }
      if left == "Extensions" { return false }
      return left <= right
    }
    return titles.map { title in
      EntitySettingGroup(
        title: title, tabs: tabs.filter { $0.group == title }.sorted { $0.orderNumber < $1.orderNumber })
    }
  }
}

/// The tab the user chose, and the entity it was chosen for. The choice does not carry over to
/// another entity, which opens on its first tab as the Electron route does.
struct EntitySettingTabSelection: Equatable {
  var entityId: String?
  var tab: String?

  /// The tab with the lowest order number.
  static func defaultTab(of tabs: [EntitySettingTab]) -> String? {
    tabs.min { $0.orderNumber < $1.orderNumber }?.id
  }

  /// The tab to show: the one the user chose for `entityId`, else the `requested` one if the entity
  /// has it, else the first.
  func resolve(for entityId: String, requested: String?, among tabs: [EntitySettingTab]) -> String? {
    if let chosen = tab(for: entityId) { return chosen }
    if let requested, tabs.contains(where: { $0.id == requested }) { return requested }
    return Self.defaultTab(of: tabs)
  }

  /// The chosen tab, when it was chosen for `entityId`.
  func tab(for entityId: String) -> String? {
    self.entityId == entityId ? tab : nil
  }
}
