/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import DesignSystem
import SidecarClient
import SwiftUI

/// The built-in categories and what the Electron app adds to them: the columns and the details of
/// clusters and web links, the add menus, and the context menus of clusters and web links.
@MainActor
enum CatalogBuiltIns {
  static let group = "entity.k8slens.dev"
  static let apiVersion = "entity.k8slens.dev/v1alpha1"

  /// General, Clusters and Web Links, in the order the renderer registers them.
  static let general = CatalogCategory(group: group, kind: "General", name: "General", icon: "settings")
  static let clusters = CatalogCategory(
    group: group, kind: "KubernetesCluster", name: "Clusters", icon: "kubernetes", systemImage: "helm")
  static let webLinks = CatalogCategory(group: group, kind: "WebLink", name: "Web Links", icon: "public")

  static func register(in feature: CatalogFeature) {
    let registry = feature.registry
    registry.add(general)
    registry.add(clusters)
    registry.add(webLinks)

    // `kubernetes-api-version-column` and `kubernetes-distribution-column`.
    registry.addColumn(
      categoryId: clusters.id,
      column: CatalogColumn(id: "version", title: "Version", priority: 30) { entity in
        let version = entity.metadataString("kubeVersion") ?? ""
        return version == "unknown" ? "" : version
      })
    registry.addColumn(
      categoryId: clusters.id,
      column: CatalogColumn(id: "distro", title: "Distro", priority: 30) { entity in
        let distro = entity.metadataString("distro") ?? ""
        return distro == "unknown" ? "" : distro
      })

    registry.addDetailItem(
      CatalogDetailItem(kind: clusters.kind, apiVersions: [apiVersion], orderNumber: 40) { entity in
        AnyView(KubernetesClusterDetails(entity: entity))
      })
    registry.addDetailItem(
      CatalogDetailItem(kind: webLinks.kind, apiVersions: [apiVersion], orderNumber: 40) { entity in
        AnyView(WeblinkDetails(entity: entity))
      })

    // `setup-kubernetes-cluster-catalog-add-menu`, with the macOS items.
    registry.addAddMenu(categoryId: clusters.id) { [weak feature] in
      [
        CatalogAddMenuItem(title: "Add from kubeconfig", icon: "text_snippet") {
          feature?.shell.navigator.navigate(to: .addCluster)
        },
        CatalogAddMenuItem(title: "Sync kubeconfig(s)", icon: "create_new_folder", isDefault: true) {
          guard let feature else { return }
          feature.openPanel { [weak feature] paths in feature?.addSyncEntries(paths) }
        },
      ]
    }
    // `setup-weblink-context-menu-open`, which adds to the add menu.
    registry.addAddMenu(categoryId: webLinks.id) { [weak feature] in
      [CatalogAddMenuItem(title: "Add web link", icon: "public") { feature?.isAddingWeblink = true }]
    }

    registry.addEntityMenu(categoryId: clusters.id) { [weak feature] entity in
      feature.map { clusterMenu(entity, feature: $0) } ?? []
    }
    // `setup-kubernetes-cluster-context-menu-open`.
    registry.addContextMenu(categoryId: clusters.id) { [weak feature] entity in
      guard let feature, entity.source == "local" else { return [] }
      return [
        CatalogEntityMenuItem(title: "Remove", icon: "delete") { [weak feature] in
          guard let feature else { return }
          Task { await feature.openDeleteClusterDialog(clusterId: entity.uid) }
        }
      ]
    }
    registry.addEntityMenu(categoryId: webLinks.id) { [weak feature] entity in
      guard let feature, entity.source == "local" else { return [] }
      return [
        CatalogEntityMenuItem(
          title: "Delete", icon: "delete", confirmMessage: "Remove Web Link \"\(entity.name)\" from Freelens?"
        ) { [weak feature] in
          feature?.weblinks.remove(id: entity.uid)
        }
      ]
    }
  }

  /// `KubernetesCluster.onContextMenuOpen`: Settings for a cluster of no source or the local
  /// source, then Disconnect while it is connected or connecting, or Connect while disconnected.
  static func clusterMenu(_ entity: CatalogEntitySummary, feature: CatalogFeature) -> [CatalogEntityMenuItem] {
    var items: [CatalogEntityMenuItem] = []
    let shell = feature.shell
    if entity.source == nil || entity.source == "local" {
      items.append(
        CatalogEntityMenuItem(title: "Settings", icon: "settings") {
          shell.navigator.navigate(to: .entitySettings(entityId: entity.uid))
        })
    }
    switch entity.phase {
    case "connected", "connecting":
      items.append(
        CatalogEntityMenuItem(title: "Disconnect", icon: "link_off") { [weak feature] in
          Task { [weak feature] in
            _ = try? await feature?.request("deactivate-cluster", .string(entity.uid))
          }
          shell.navigator.navigate(to: .catalog())
        })
    case "disconnected":
      items.append(
        CatalogEntityMenuItem(title: "Connect", icon: "link") {
          shell.navigator.navigate(to: .cluster(id: entity.uid))
        })
    default:
      break
    }
    return items
  }
}

/// `kubernetes-cluster-details`: the distribution and the version of a cluster.
struct KubernetesClusterDetails: View {
  let entity: CatalogEntitySummary

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      DetailSectionTitle("Kubernetes Information")
      DetailRow("Distribution", value: entity.metadataString("distro").flatMap { $0.isEmpty ? nil : $0 } ?? "unknown")
      DetailRow(
        "Kubernetes Version", value: entity.metadataString("kubeVersion").flatMap { $0.isEmpty ? nil : $0 } ?? "unknown")
    }
  }
}

/// `weblink-details`: the address of a web link.
struct WeblinkDetails: View {
  let entity: CatalogEntitySummary

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      DetailSectionTitle("More Information")
      DetailRow("URL", value: entity.url)
    }
  }
}
