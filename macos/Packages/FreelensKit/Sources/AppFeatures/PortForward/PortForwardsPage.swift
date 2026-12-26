/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import DesignSystem
import SwiftUI

/// The actions of a forward in its menu and in the toolbar of its details (`PortForwardMenu`): Open
/// while it runs, Edit, Stop or Start, and Delete.
@MainActor
struct PortForwardActions {
  let service: PortForwardService
  let store: PortForwardStore
  let clusterId: String
  let confirm: ConfirmPresenter

  func items(for forward: ForwardedPort) -> [ObjectMenuItem] {
    var items: [ObjectMenuItem] = []
    if forward.status == .active {
      items.append(
        ObjectMenuItem(id: "port-forward-open", title: "Open", systemImage: "safari", help: "Open in browser") {
          service.open(forward)
        })
    }
    items.append(
      ObjectMenuItem(id: "port-forward-edit", title: "Edit", systemImage: "pencil", help: "Change port or protocol") {
        service.openDialog(clusterId: clusterId, forward: forward)
      })
    if forward.status == .active {
      items.append(
        ObjectMenuItem(id: "port-forward-stop", title: "Stop", systemImage: "stop.fill", help: "Stop port-forward") {
          Task { await stop(forward) }
        })
    } else {
      items.append(
        ObjectMenuItem(id: "port-forward-start", title: "Start", systemImage: "play.fill", help: "Start port-forward") {
          Task { await start(forward) }
        })
    }
    items.append(
      ObjectMenuItem(
        id: "port-forward-delete", title: "Delete", systemImage: "trash", role: .destructive,
        action: confirm.withConfirmation(
          ConfirmRequest(
            message: Self.removeMessage([forward]), labelOk: "Remove", okRole: .destructive,
            ok: { await remove([forward]) }))))
    return items
  }

  /// "Stop forwarding from **8080, 9090**?"
  static func removeMessage(_ forwards: [ForwardedPort]) -> AttributedString {
    var builder = MessageBuilder()
    builder.plain("Stop forwarding from ")
    builder.bold(forwards.map { String($0.forwardPort) }.joined(separator: ", "))
    builder.plain("?")
    return builder.message
  }

  func start(_ forward: ForwardedPort) async {
    guard let result = try? await store.start(forward) else { return }
    if result.status == .disabled {
      service.notifications?.showError(PortForwardService.startFailedMessage(forward))
    }
  }

  func stop(_ forward: ForwardedPort) async {
    do {
      try await store.stop(forward)
    } catch {
      service.notifications?.showError(
        "Error occurred stopping the port-forward from port \(forward.forwardPort). The port-forward may still be active."
      )
    }
  }

  func remove(_ forwards: [ForwardedPort]) async {
    let removals = await store.removeAll(forwards)
    for (forward, removal) in zip(forwards, removals) where removal.stopFailed {
      service.notifications?.showError(
        "Error occurred stopping the port-forward from port \(forward.forwardPort). The port-forward may still be active."
      )
    }
  }
}

/// The page of the forwards: the table, its search, sort and columns, the menu of each row and the
/// details panel (`PortForwards`).
struct PortForwardsPage: View {
  let context: ResourceContext

  @State private var selection: Set<String> = []
  @State private var detailId: String?

  private var resources: ClusterResources { context.resources }
  private var service: PortForwardService { resources.portForwards }
  private var store: PortForwardStore { service.store(for: context) }
  private var actions: PortForwardActions {
    PortForwardActions(service: service, store: store, clusterId: context.clusterId, confirm: context.confirm)
  }

  static let tableId = "port_forwards"

  var body: some View {
    let store = store
    let actions = actions
    ListLayout(
      title: "Port Forwarding", tableId: Self.tableId, items: store.forwards, state: store.isReady ? .loaded : .loading,
      columns: Self.columns(context: context), searchFilters: [{ $0.searchFields }], search: search, sort: sort,
      hiddenColumns: hiddenColumns, isConfigurable: true, selection: $selection, detailItem: detailItem,
      rowName: { $0.name },
      actions: ListActions(
        rowMenu: { actions.items(for: $0) }, remove: { await actions.remove($0) },
        customizeRemove: { RemoveQuestion(message: PortForwardActions.removeMessage($0)) }),
      confirm: context.confirm
    )
    .toolbar {
      ToolbarItem {
        Toggle(
          "Link Search", systemImage: "link",
          isOn: Binding { resources.isSearchLinked } set: { setSearchLinked($0) }
        )
        .toggleStyle(.button)
        .help(resources.isSearchLinked ? "Unlink search (per-view)" : "Link search (shared)")
      }
    }
    .detailPanel(
      isPresented: Binding {
        selected != nil && context.session.detailsLink == nil
      } set: { shown in
        if !shown { detailId = nil }
      }
    ) {
      if let selected {
        PortForwardDetails(forward: selected, context: context, actions: actions) { detailId = nil }
          .id(selected.id)
      }
    }
  }

  private var selected: ForwardedPort? {
    detailId.flatMap { store.forward(withId: $0) }
  }

  // MARK: Columns

  static func columns(context: ResourceContext) -> [ListColumn<ForwardedPort>] {
    [
      .text(id: "name", title: "Name", minWidth: 120, idealWidth: 200) { $0.name },
      ListColumn(
        id: "namespace", title: "Namespace", minWidth: 80, idealWidth: 140, sortKey: { .text($0.namespace) }
      ) { forward in
        ResourceCells.namespaceBadge(forward.namespace, context: context)
      },
      .text(id: "kind", title: "Kind", minWidth: 60, idealWidth: 80) { $0.kind },
      ListColumn(id: "port", title: "Pod Port", minWidth: 60, idealWidth: 80, sortKey: { .number(Double($0.port)) }) {
        ResourceCells.text(String($0.port))
      },
      ListColumn(
        id: "forwardPort", title: "Local Port", minWidth: 60, idealWidth: 80, sortKey: { .number(Double($0.forwardPort)) }
      ) { ResourceCells.text(String($0.forwardPort)) },
      .text(id: "protocol", title: "Protocol", minWidth: 60, idealWidth: 80) { $0.protocolName },
      // The Electron column sorts by nothing: it has no sorting callback.
      .text(id: "address", title: "Address", minWidth: 80, idealWidth: 120, sortable: false) { $0.address },
      ListColumn(id: "status", title: "Status", minWidth: 60, idealWidth: 80, sortKey: { .text($0.status.rawValue) }) {
        ResourceCells.status($0.status.rawValue, tone: $0.status.tone)
      },
    ]
  }

  // MARK: Bindings

  private var detailItem: Binding<String?> {
    Binding {
      detailId.flatMap { store.forward(withId: $0)?.id }
    } set: { id in
      if id != nil { context.session.detailsLink = nil }
      detailId = id
    }
  }

  private var sort: Binding<ListSortParams> {
    let settings = resources.tableSettings
    let clusterId = context.clusterId
    return Binding {
      settings.sort(clusterId: clusterId, tableId: Self.tableId, default: ListSortParams())
    } set: {
      settings.setSort($0, clusterId: clusterId, tableId: Self.tableId)
    }
  }

  private var hiddenColumns: Binding<HiddenColumns> {
    let resources = resources
    return Binding {
      resources.preferences.hiddenColumns
    } set: {
      resources.preferences.setHiddenColumns($0)
    }
  }

  private var searchKey: String {
    ResourceSearches.key(
      clusterId: context.clusterId, namespaces: context.session.selection.contextNamespaces, prompt: defaultSearchPrompt,
      isLinked: resources.isSearchLinked)
  }

  private var search: Binding<String> {
    let searches = resources.searches
    let key = searchKey
    return Binding { searches.value(for: key) } set: { searches.set($0, for: key) }
  }

  private func setSearchLinked(_ linked: Bool) {
    let current = resources.searches.value(for: searchKey)
    resources.setSearchLinked(linked)
    if !current.isEmpty { resources.searches.set(current, for: searchKey) }
  }
}

extension ForwardedPort.Status {
  /// `--colorOk` for an active forward and `--colorSoftError` for a disabled one.
  var tone: StatusTone {
    switch self {
    case .active: .ok
    case .disabled: .softError
    }
  }
}

/// The details of a forward (`PortForwardDetails`).
struct PortForwardDetails: View {
  let forward: ForwardedPort
  let context: ResourceContext
  let actions: PortForwardActions
  let close: () -> Void

  var body: some View {
    DetailPanel(title: "Port Forward: \(forward.browserAddress)", actions: actions.items(for: forward), onClose: close) {
      DetailRow("Resource Name") { resourceName }
      DetailRow("Namespace", value: forward.namespace)
      DetailRow("Kind", value: forward.kind)
      DetailRow("Pod Port", value: String(forward.port))
      DetailRow("Local Port", value: String(forward.forwardPort))
      DetailRow("Protocol", value: forward.protocolName)
      DetailRow("Address", value: forward.address)
      DetailRow("Status") {
        Text(forward.status.rawValue).foregroundStyle(forward.status.tone.text)
      }
    }
  }

  /// A link to the pod or the service; any other kind shows the name only.
  @ViewBuilder private var resourceName: some View {
    if let link = Self.link(for: forward, context: context) {
      ResourceCells.link(forward.name, to: link, context: context)
    } else {
      Text(forward.name)
    }
  }

  static func link(for forward: ForwardedPort, context: ResourceContext) -> ResourceLink? {
    let kind: String
    switch forward.kind {
    case "pod": kind = "Pod"
    case "service": kind = "Service"
    default: return nil
    }
    return context.link(kind: kind, apiVersion: "v1", name: forward.name, namespace: forward.namespace)
  }
}
