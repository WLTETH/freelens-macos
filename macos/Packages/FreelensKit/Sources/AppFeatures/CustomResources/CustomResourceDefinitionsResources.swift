/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import AppKit
import DesignSystem
import Foundation
import KubeKit
import SidecarClient
import SwiftUI

/// The definitions list at `/crd/definitions` and the details of a definition
/// (`CustomResourceDefinitions` and `CustomResourceDefinitionDetails` of the Electron app).
@MainActor
enum CustomResourceDefinitionsResources {
  static let path = "/crd/definitions"

  enum Column {
    static let kind = "kind"
    static let group = "group"
    static let version = "version"
    static let shortNames = "shortNames"
    static let scope = "scope"
    static let age = "age"
  }

  /// The order of the definition store: by group, then by name (`sorting` of the store).
  static let order: @Sendable (CustomResourceDefinition, CustomResourceDefinition) -> Bool = { left, right in
    if left.group != right.group { return left.group < right.group }
    return left.name < right.name
  }

  static var kind: ResourceKind<CustomResourceDefinition> {
    ResourceKind(
      CustomResourceDefinition.self, storeOrder: order,
      details: { definition, context in AnyView(CustomResourceDefinitionDetails(definition: definition, context: context)) })
  }

  static var list: ResourceList<CustomResourceDefinition> {
    var list = ResourceList(
      kind: kind, title: "Custom Resources", tableId: "crd",
      searchFilters: [
        { [$0.resourceKind] }, { [$0.group] }, { [$0.version ?? ""] }, { [$0.scope ?? ""] },
      ],
      isConfigurable: true, columns: columns)
    list.toolbar = { context in AnyView(CustomResourceGroupSelect(catalog: context.session.customResources)) }
    list.rowFilter = { context in
      let selected = context.session.customResources.selectedGroups
      return { selected.isEmpty || selected.contains($0.group) }
    }
    return list
  }

  static func columns(_ context: ResourceContext) -> [ResourceColumn<CustomResourceDefinition>] {
    [
      ResourceColumn(
        id: Column.kind, title: "Resource", minWidth: 120, idealWidth: 200, sortKey: { .text($0.resourceKind) }
      ) { definition in
        Button {
          context.navigate(toPage: definition.resourceUrl)
        } label: {
          Text(definition.resourceKind)
            .lineLimit(1)
            .truncationMode(.tail)
            .foregroundStyle(.link)
        }
        .buttonStyle(.plain)
        .help(definition.resourceKind)
      },
      .text(id: Column.group, title: "Group", minWidth: 120, idealWidth: 220) { $0.group },
      .text(id: Column.version, title: "Version", minWidth: 60, idealWidth: 80) { $0.version ?? "" },
      .text(id: Column.shortNames, title: "Short Names", minWidth: 80, idealWidth: 140, sortable: false) {
        ($0.names?.shortNames ?? []).joined(separator: ",")
      },
      .text(id: Column.scope, title: "Scope", minWidth: 70, idealWidth: 90) { $0.scope ?? "" },
      .age(id: Column.age),
    ]
  }

  static var registrations: [ClusterResourceRegistration] { [.list(path, list)] }
}

/// The groups the definitions list shows, chosen in its toolbar. No group chosen shows all of them.
struct CustomResourceGroupSelect: View {
  let catalog: CustomResourceCatalog
  @State private var isShown = false

  static let allGroups = "All groups"

  /// `getPlaceholder`.
  static func placeholder(selected: Set<String>) -> String {
    guard !selected.isEmpty else { return allGroups }
    let prefix = selected.count == 1 ? "Group" : "Groups"
    return "\(prefix): \(selected.sorted().joined(separator: ", "))"
  }

  var body: some View {
    let groups = catalog.groups
    let selected = catalog.selectedGroups
    Button {
      isShown.toggle()
    } label: {
      Label(Self.placeholder(selected: selected), systemImage: "folder")
    }
    .help("Filter by group")
    .accessibilityLabel("Groups")
    .accessibilityValue(Self.placeholder(selected: selected))
    .popover(isPresented: $isShown, arrowEdge: .bottom) {
      ScrollView {
        VStack(alignment: .leading, spacing: 2) {
          row(Self.allGroups, isSelected: selected.contains(Self.allGroups)) { catalog.clearSelectedGroups() }
          ForEach(groups, id: \.self) { group in
            row(group, isSelected: selected.isEmpty || selected.contains(group), systemImage: "folder") {
              catalog.toggleGroup(group)
            }
          }
        }
        .padding(8)
      }
      .frame(minWidth: 240, maxHeight: 360)
    }
  }

  private func row(_ title: String, isSelected: Bool, systemImage: String? = nil, action: @escaping () -> Void)
    -> some View
  {
    Button(action: action) {
      HStack(spacing: 6) {
        if let systemImage { Image(systemName: systemImage).imageScale(.small) }
        Text(title)
        Spacer(minLength: 12)
        if isSelected { Image(systemName: "checkmark").imageScale(.small) }
      }
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityAddTraits(isSelected ? .isSelected : [])
  }
}

extension CustomResourceCatalog {
  /// The groups of the definitions, in the order of the store.
  var groups: [String] {
    var seen: Set<String> = []
    return definitions.map(\.group).filter { seen.insert($0).inserted }
  }
}

/// The details of a definition, after its metadata.
struct CustomResourceDefinitionDetails: View {
  let definition: CustomResourceDefinition
  let context: ResourceContext

  /// `getConversion`: the conversion as compact JSON, nothing without one.
  static func conversion(of definition: CustomResourceDefinition) -> String {
    definition.spec?.conversion.map { JSONText.stringify($0) } ?? ""
  }

  /// `getValidation`: the schema of the preferred version as JSON with two spaces, or nothing when
  /// the version has none.
  static func validation(of definition: CustomResourceDefinition) -> String? {
    guard let validation = definition.preferredVersion?.schema else { return nil }
    var object: [String: JSONValue] = [:]
    if let schema = validation.openAPIV3Schema { object["openAPIV3Schema"] = schema }
    return JSONText.stringify(.object(object), indent: 2)
  }

  var body: some View {
    let names = definition.names
    let printerColumns = definition.printerColumns()
    DetailRow("Group", value: definition.group)
    DetailRow("Versions") {
      VStack(alignment: .leading, spacing: 2) {
        ForEach(definition.versions ?? [], id: \.self) { version in
          HStack(spacing: 4) {
            Text(version)
            if version == definition.version {
              Image(systemName: "star.fill")
                .imageScale(.small)
                .help("Preferred Version")
                .accessibilityLabel("Preferred Version")
            }
          }
        }
      }
    }
    DetailRow("Stored Versions") {
      VStack(alignment: .leading, spacing: 2) {
        ForEach(definition.storedVersions.split(separator: ", ").map(String.init), id: \.self) { Text($0) }
      }
    }
    DetailRow("Scope", value: definition.scope)
    DetailRow("Resource") {
      Button {
        context.navigate(toPage: definition.resourceUrl)
      } label: {
        Text(definition.resourceTitle).foregroundStyle(.link)
      }
      .buttonStyle(.plain)
    }
    DetailRow("Conversion") {
      CustomResourceCodeBlock(text: Self.conversion(of: definition), height: nil)
    }
    ConfigConditionsRow(conditions: definition.conditions)
    DetailSectionTitle("Names")
    NetworkTable(
      columns: [
        NetworkTableColumn<CustomResourceDefinitionNames>.text("plural", "plural") { $0.plural },
        .text("singular", "singular") { $0.singular ?? "" },
        .text("kind", "kind") { $0.kind },
        .text("listKind", "listKind") { $0.listKind ?? "" },
        .text("shortNames", "shortNames") { ($0.shortNames ?? []).joined(separator: ",") },
      ], rows: names.map { [$0] } ?? [])
    if !printerColumns.isEmpty {
      DetailSectionTitle("Additional Printer Columns")
      NetworkTable(
        columns: [
          NetworkTableColumn<AdditionalPrinterColumn>.text("name", "Name") { $0.name },
          .text("type", "Type") { $0.type ?? "" },
          NetworkTableColumn("json-path", "JSON Path") { column in
            Badge(column.jsonPath ?? "", size: .small)
          },
        ], rows: printerColumns)
    }
    if let validation = Self.validation(of: definition) {
      DetailSectionTitle("Validation")
      CustomResourceCodeBlock(text: validation, height: 400)
    }
  }
}

/// A read-only text in a monospaced font that scrolls and copies (`CopyableMonacoEditor` and a
/// read-only `Input` of the Electron details).
struct CustomResourceCodeBlock: View {
  let text: String
  /// The height of the block, or `nil` to size it to the text.
  let height: CGFloat?
  @State private var didCopy = false

  var body: some View {
    ZStack(alignment: .topTrailing) {
      ScrollView([.vertical, .horizontal]) {
        Text(text)
          .font(.system(.callout, design: .monospaced))
          .textSelection(.enabled)
          .frame(maxWidth: .infinity, alignment: .leading)
          .padding(6)
      }
      .frame(height: height)
      .frame(maxHeight: height == nil ? 240 : nil)
      .fixedSize(horizontal: false, vertical: height == nil)
      .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 4))
      if !text.isEmpty {
        Button {
          NSPasteboard.general.clearContents()
          NSPasteboard.general.setString(text, forType: .string)
          didCopy = true
        } label: {
          Image(systemName: didCopy ? "checkmark" : "doc.on.doc")
        }
        .buttonStyle(.borderless)
        .help("Copy")
        .accessibilityLabel("Copy")
        .padding(6)
      }
    }
  }
}
