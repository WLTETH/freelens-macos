/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import DesignSystem
import Foundation
import KubeKit
import SidecarClient
import SwiftUI

/// The custom resources: the definitions page, one list page for every custom resource at
/// `/crd/<group>/<plural>`, and their details (`custom-resources` and
/// `custom-resource-definitions` of the Electron app).
@MainActor
enum CustomResourcesResources {
  /// The first segment of the path of every custom resource list.
  static let path = "/crd"

  static var registrations: [ClusterResourceRegistration] {
    CustomResourceDefinitionsResources.registrations + [
      .page(path) { context in CustomResourcesPage(context: context) }
    ]
  }

  /// The kind of the objects of a custom resource: its details show the printer columns of its
  /// definition. The same for every custom resource, with the resource of each.
  static func kind(resource: KubeResource) -> ResourceKind<CustomResource> {
    ResourceKind(
      CustomResource.self, resource: resource,
      details: { object, context in AnyView(CustomResourceDetails(object: object, context: context)) })
  }

  /// The group and plural name of the path `/crd/<group>/<plural>`.
  static func route(of page: String) -> (group: String, plural: String)? {
    let segments = ClusterResourcePage.segments(page).map { String($0).removingPercentEncoding ?? String($0) }
    guard segments.count >= 3, segments[0] == "crd" else { return nil }
    return (segments[1], segments[2])
  }

  static func path(group: String, plural: String) -> String { "/crd/\(group)/\(plural)" }

  /// The list of a custom resource, with a column for each printer column of its definition.
  static func list(_ listed: ListedCustomResource) -> ResourceList<CustomResource> {
    let resource = listed.resource
    var list = ResourceList(
      kind: kind(resource: resource), title: listed.kind,
      tableId: "crd_resources_\(ResourceLink.apiBase(of: resource))", searchPlaceholder: "\(listed.kind) search ...",
      isConfigurable: true,
      columns: { context in columns(of: listed, context: context) })
    var message = "Failed to load \(listed.plural)"
    if let version = listed.unservedVersion {
      message += "\nPreferred version (\(listed.group)/\(version)) is not served"
    }
    list.failedToLoadMessage = message
    return list
  }

  static func columns(of listed: ListedCustomResource, context: ResourceContext) -> [ResourceColumn<CustomResource>] {
    var columns: [ResourceColumn<CustomResource>] = [.name()]
    if listed.resource.isNamespaced { columns.append(.namespace(context: context)) }
    for column in listed.columns {
      let jsonPath = column.jsonPath ?? ""
      columns.append(
        ResourceColumn(
          id: column.name, title: column.name.startCase, minWidth: 80, idealWidth: 140,
          sortKey: { .text($0.text(at: jsonPath)) }
        ) { object in
          ResourceCells.text(object.text(at: jsonPath))
        })
    }
    columns.append(.age())
    return columns
  }
}

/// The page of a custom resource: its list, from its definition or from the discovery.
struct CustomResourcesPage: View {
  let context: ResourceContext

  var body: some View {
    let catalog = context.session.customResources
    let known = context.frame.state(of: context.clusterId).knownResources
    if let route = CustomResourcesResources.route(of: context.page),
      let listed = catalog.listed(group: route.group, plural: route.plural, known: known)
    {
      // One page serves every custom resource, so each gets a list of its own.
      ResourceListPage(list: CustomResourcesResources.list(listed), context: context)
        .id(listed.resource)
    } else if !catalog.isLoaded && !catalog.failedLoading {
      ProgressView()
        .controlSize(.large)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityLabel("Loading")
    } else {
      Color.clear
    }
  }
}

/// The details of an object of a custom resource, after its metadata: a row for each printer column
/// of the version of the object, then its conditions (`CustomResourceDetails`).
struct CustomResourceDetails: View {
  let object: CustomResource
  let context: ResourceContext

  /// `getPrinterColumnsOfObject`: the columns of the version the object is in, without `Age`. The
  /// columns of the preferred version when the definition does not list the version, or is a
  /// `v1beta1` one, whose columns are not per version.
  static func printerColumns(of definition: CustomResourceDefinition, for object: CustomResource) -> [AdditionalPrinterColumn] {
    let apiVersion = object.apiVersion ?? ""
    let separator = apiVersion.firstIndex(of: "/")
    let group = separator.map { String(apiVersion[..<$0]) } ?? ""
    let versionName = separator.map { String(apiVersion[apiVersion.index(after: $0)...]) } ?? apiVersion
    guard definition.apiVersion == "apiextensions.k8s.io/v1", group == definition.group,
      let version = definition.spec?.versions?.first(where: { $0.name == versionName })
    else { return definition.printerColumns() }
    return (version.additionalPrinterColumns ?? []).filter { $0.name.lowercased() != "age" }
  }

  var body: some View {
    let catalog = context.session.customResources
    let definition = catalog.definition(for: object)
    let columns = definition.map { Self.printerColumns(of: $0, for: object) } ?? []
    ForEach(Array(columns.enumerated()), id: \.offset) { _, column in
      DetailRow(column.name.startCase) {
        CustomResourceValue(value: object.value(at: column.jsonPath ?? ""))
      }
    }
    ConfigConditionsRow(conditions: object.conditions)
  }
}

/// A value of a printer column in the details (`convertSpecValue`): a list as bullets, an object as
/// JSON, a boolean as a badge, a string or a number as text, and nothing for the rest.
struct CustomResourceValue: View {
  let value: JSONValue?

  var body: some View {
    switch value {
    case .some(.array(let items)):
      VStack(alignment: .leading, spacing: 2) {
        ForEach(Array(items.enumerated()), id: \.offset) { _, item in
          HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text("•")
            CustomResourceValue(value: item)
          }
        }
      }
    case .some(.object(let members)):
      CustomResourceCodeBlock(text: JSONText.stringify(.object(members), indent: 2), height: nil)
    case .some(.bool(let flag)):
      BooleanBadge(flag)
    case .some(.string(let text)):
      Text(text)
    case .some(.number(let number)):
      Text(JSONText.numberText(number))
    default:
      EmptyView()
    }
  }
}

/// The custom resources in the sidebar of a cluster: a group for each API group, under Custom
/// Resources, with an item for each custom resource.
enum CustomResourceSidebar {
  /// The ids of the items of custom resources start with this, as the favorites expect.
  static let groupPrefix = "sidebar-item-custom-resource-group"

  /// `formatResourceKind`: a space where a word of the kind starts, as `HTTPRoute` is `HTTP Route`.
  static func formatKind(_ kind: String) -> String {
    let characters = Array(kind)
    var result = ""
    for (index, character) in characters.enumerated() {
      if index > 0 {
        let previous = characters[index - 1]
        let isAfterLower = previous.isLowercase && character.isUppercase
        let startsWord =
          previous.isUppercase && character.isUppercase && index + 1 < characters.count
          && characters[index + 1].isLowercase
        if isAfterLower || startsWord { result += " " }
      }
      result.append(character)
    }
    return result
  }

  /// The items of the custom resources. The group items come in the order of their first custom
  /// resource, and each item shows when the user may list its resource.
  @MainActor
  static func registrations(
    entries: [CustomResourceCatalog.Entry], state: ClusterState, page: String?, open: @escaping @MainActor (String) -> Void
  ) -> [SidebarItemRegistration] {
    var groups: [String] = []
    var byGroup: [String: [CustomResourceCatalog.Entry]] = [:]
    for entry in entries {
      if byGroup[entry.group] == nil { groups.append(entry.group) }
      byGroup[entry.group, default: []].append(entry)
    }
    let current = page.map { String($0.prefix { $0 != "?" && $0 != "#" }) }
    return groups.enumerated().flatMap { groupIndex, group -> [SidebarItemRegistration] in
      let groupId = "\(groupPrefix)-\(group)"
      // A dot is followed by a zero-width space, so that the title may break a line there.
      let header = SidebarItemRegistration(
        id: groupId, parentId: ClusterSidebarMenu.ID.customResources,
        title: group.replacingOccurrences(of: ".", with: "\u{200B}."), orderNumber: Double(groupIndex + 1),
        action: {})
      let items = (byGroup[group] ?? []).enumerated().map { index, entry in
        let path = CustomResourcesResources.path(group: entry.group, plural: entry.plural)
        return SidebarItemRegistration(
          id: "\(groupId)/\(entry.plural)", parentId: groupId, title: formatKind(entry.kind),
          orderNumber: Double(index), isActive: current == path,
          isVisible: state.shows(apiName: entry.plural, group: entry.group), action: { open(path) })
      }
      return [header] + items
    }
  }
}
