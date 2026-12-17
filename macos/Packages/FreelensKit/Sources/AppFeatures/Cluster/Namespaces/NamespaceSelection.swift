/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation
import KubeKit
import Observation

/// The namespaces the user selected in a cluster, and the namespaces the cluster offers.
///
/// It is `NamespaceStore` and `clusterFrameContextForNamespacedResources` of the Electron app in
/// one place, with the storage `selected_namespaces` of the cluster frame. Pages that list
/// namespaced objects read `filter`.
@MainActor
@Observable
public final class NamespaceSelection {
  public let clusterId: String
  @ObservationIgnored private let defaults: UserDefaults

  /// The namespaces the user limited the cluster to in its settings (`Cluster.accessibleNamespaces`).
  public var accessibleNamespaces: [String] = []
  /// The namespaces of the cluster, from the namespace store.
  public var storeNamespaces: [String] = []
  /// The namespaces main found the user may use (`Cluster.allowedNamespaces`).
  public var allowedNamespaces: [String] = []
  public var isGlobalWatchEnabled = false

  /// What the user picked, or `nil` until they pick something.
  private var stored: [String]?
  /// Where the namespaces of the menu stood when it opened, for the order of its options.
  private var orderSnapshot: Set<String> = []

  public init(clusterId: String, defaults: UserDefaults = .standard) {
    self.clusterId = clusterId
    self.defaults = defaults
    stored = defaults.stringArray(forKey: Self.key(clusterId))
  }

  static func key(_ clusterId: String) -> String { "selectedNamespaces.\(clusterId)" }

  // MARK: What is selected

  /// The namespaces the user picked. Without a pick it is `default` when the cluster allows it, else
  /// the first allowed namespace (`selected-namespaces-storage`). Empty means all.
  public var selectedNamespaces: [String] {
    if let stored { return stored }
    return allowedNamespaces.contains("default") ? ["default"] : Array(allowedNamespaces.prefix(1))
  }

  /// The namespaces the cluster offers: the ones of its settings, else the ones of the namespace
  /// store, else the allowed ones (`allNamespaces` of the namespaced context).
  public var allNamespaces: [String] {
    if !accessibleNamespaces.isEmpty { return accessibleNamespaces }
    if !storeNamespaces.isEmpty { return storeNamespaces }
    return allowedNamespaces
  }

  /// The namespaces that the lists show: the selected ones, or all of them when none is selected.
  public var contextNamespaces: [String] {
    selectedNamespaces.isEmpty ? allNamespaces : selectedNamespaces
  }

  /// Whether the user selected nothing, which means all (`areAllSelectedImplicitly`).
  public var areAllSelectedImplicitly: Bool { selectedNamespaces.isEmpty }

  public var filter: NamespaceFilter {
    NamespaceFilter(
      allNamespaces: allNamespaces, selectedNamespaces: selectedNamespaces,
      accessibleNamespaces: accessibleNamespaces, isGlobalWatchEnabled: isGlobalWatchEnabled)
  }

  /// The text of the selector: `NonInjectedPlaceholder`.
  public var summary: String {
    // The store has no selection when the user picked none, and then lists its own namespaces.
    let namespaces = selectedNamespaces.isEmpty ? storeNamespaces : selectedNamespaces
    if areAllSelectedImplicitly || namespaces.isEmpty { return "All namespaces" }
    let prefix = namespaces.count == 1 ? "Namespace" : "Namespaces"
    return "\(prefix): \(namespaces.joined(separator: ", "))"
  }

  // MARK: Changing it

  /// Selects every namespace, including those that appear later.
  public func selectAll() { store([]) }

  /// Makes `namespace` the only selected one.
  public func selectSingle(_ namespace: String) { store([namespace]) }

  /// Selects or deselects `namespace`. A namespace that was selected implicitly ends up deselected.
  public func toggleSingle(_ namespace: String) {
    var next = contextNamespaces
    if let index = next.firstIndex(of: namespace) {
      next.remove(at: index)
    } else {
      next.append(namespace)
    }
    store(next)
  }

  /// A choice in the menu, as `onChange` of the model does: All Namespaces selects all; another
  /// namespace becomes the single selection, or, while the modifier key (Command) is held and not
  /// all are selected implicitly, is toggled.
  public func choose(_ option: NamespaceOption, modifierPressed: Bool) {
    switch option {
    case .all:
      didToggle = false
      selectAll()
    case .namespace(let name):
      if modifierPressed && !areAllSelectedImplicitly {
        didToggle = true
        toggleSingle(name)
      } else {
        didToggle = false
        selectSingle(name)
      }
    }
  }

  /// Whether the last choice toggled a namespace. Only then does the menu stay open; any other
  /// choice closes it.
  public private(set) var didToggle = false

  /// The Command key was released. Returns whether the menu closes: it does after a toggle, which
  /// kept it open only while the key was held.
  public func modifierReleased() -> Bool {
    defer { didToggle = false }
    return didToggle
  }

  /// Drops `namespaces` from what the user picked, as the namespace store does when it deletes one
  /// (`clearSelected`). Nothing changes while the user picked nothing.
  public func clearSelected(_ namespaces: [String]) {
    guard let stored else { return }
    store(stored.filter { !namespaces.contains($0) })
  }

  private func store(_ namespaces: [String]) {
    stored = namespaces
    defaults.set(namespaces, forKey: Self.key(clusterId))
  }

  // MARK: The menu

  public enum NamespaceOption: Hashable, Sendable {
    case all
    case namespace(String)
  }

  /// Remembers which namespaces are selected as the menu opens: they come first in its list until
  /// it opens again.
  public func menuOpened() {
    orderSnapshot = Set(contextNamespaces)
    didToggle = false
  }

  /// The options of the menu: All Namespaces, then the namespaces with the ones that were
  /// selected when the menu opened first.
  public var options: [NamespaceOption] {
    let namespaces = allNamespaces
    let selected = namespaces.filter { orderSnapshot.contains($0) }
    let others = namespaces.filter { !orderSnapshot.contains($0) }
    return [.all] + (selected + others).map(NamespaceOption.namespace)
  }

  /// The options of the menu that match the text typed into its search field, as the default filter
  /// of `Select` does (`createFilter` of react-select): the text is trimmed, the case and the
  /// accents are ignored, and it may match anywhere in "label value", which is the name twice for a
  /// namespace and the label alone for All Namespaces. All Namespaces goes when it does not match.
  public func options(matching search: String) -> [NamespaceOption] {
    let needle = Self.normalized(search)
    guard !needle.isEmpty else { return options }
    return options.filter { option in
      let text =
        switch option {
        case .all: "All Namespaces"
        case .namespace(let name): "\(name) \(name)"
        }
      return Self.normalized(text).contains(needle)
    }
  }

  private static func normalized(_ text: String) -> String {
    text.trimmingCharacters(in: .whitespacesAndNewlines).folding(
      options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
  }

  /// Whether the option shows a check mark. All Namespaces never does.
  public func isSelected(_ option: NamespaceOption) -> Bool {
    switch option {
    case .all: false
    case .namespace(let name): contextNamespaces.contains(name)
    }
  }
}
