/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation
import Observation
import SidecarClient
import SwiftUI

/// The tabs of the terminal page, which belong to no cluster (`StandaloneTerminalTabsStore`). Only the
/// list is saved, in the local storage of the app; the shells live as long as the app.
@MainActor
@Observable
final class StandaloneTerminalTabs {
  struct Tab: Identifiable, Equatable {
    var id: String
    var title: String
  }

  static let storageKey = "standalone-terminals"
  private static let storage: JSONValue = .object(["type": "app"])

  private(set) var tabs: [Tab] = []
  private(set) var selectedTabId: String?
  @ObservationIgnored private var isLoaded = false
  @ObservationIgnored private var saving: Task<Void, Never>?
  @ObservationIgnored private let messaging: @MainActor () -> (any ShellMessaging)?

  init(messaging: @escaping @MainActor () -> (any ShellMessaging)?) {
    self.messaging = messaging
  }

  var selected: Tab? { tabs.first { $0.id == selectedTabId } ?? tabs.first }

  /// Reads the saved tabs once, and opens one when there is none.
  func load() async {
    if !isLoaded, let messaging = messaging(), let state = await read(messaging), !isLoaded {
      isLoaded = true
      let saved = state[Self.storageKey]
      if case .array(let entries)? = saved?["tabs"] {
        tabs = entries.compactMap { entry in
          guard let id = entry["id"]?.stringValue else { return nil }
          return Tab(id: id, title: entry["title"]?.stringValue ?? "Terminal")
        }
      }
      selectedTabId = saved?["selectedTabId"]?.stringValue
    }
    if isLoaded, tabs.isEmpty { add() }
  }

  func add() {
    let tab = Tab(id: UUID().uuidString.lowercased(), title: "Terminal \(tabs.count + 1)")
    tabs.append(tab)
    selectedTabId = tab.id
    save()
  }

  func select(_ id: String) {
    selectedTabId = id
    save()
  }

  func close(_ id: String) {
    guard let index = tabs.firstIndex(where: { $0.id == id }) else { return }
    tabs.remove(at: index)
    if selectedTabId == id {
      // The neighbour that took its place, or the one before it.
      selectedTabId = tabs.indices.contains(index) ? tabs[index].id : tabs.last?.id
    }
    save()
  }

  private func read(_ messaging: any ShellMessaging) async -> [String: JSONValue]? {
    guard let answer = try? await messaging.request("read-frame-local-storage", payload: Self.storage),
      answer["callWasSuccessful"] == .bool(true), case .object(let state)? = answer["response"]
    else { return nil }
    return state
  }

  /// Waits for the saves that are under way.
  func flush() async { await saving?.value }

  private func save() {
    guard isLoaded else { return }
    let previous = saving
    saving = Task {
      await previous?.value
      // Read first: main replaces the whole file.
      guard let messaging = messaging(), var state = await read(messaging) else { return }
      var entry: [String: JSONValue] = [
        "tabs": .array(tabs.map { .object(["id": .string($0.id), "title": .string($0.title)]) })
      ]
      if let selectedTabId { entry["selectedTabId"] = .string(selectedTabId) }
      state[Self.storageKey] = .object(entry)
      _ = try? await messaging.request(
        "write-frame-local-storage", payload: .object(["storage": Self.storage, "state": .object(state)]))
    }
  }
}

/// The page of the route `/terminal`.
@MainActor
struct StandaloneTerminalPageProvider: ShellPageProvider {
  let center: DockCenter
  let tabs: StandaloneTerminalTabs

  init(center: DockCenter) {
    self.center = center
    tabs = StandaloneTerminalTabs { [weak center] in center?.shell?.messaging }
  }

  func content(for route: ShellRoute, model: ShellModel) -> AnyView? {
    guard route == .terminal else { return nil }
    return AnyView(StandaloneTerminalPage(center: center, tabs: tabs))
  }
}

private struct StandaloneTerminalPage: View {
  let center: DockCenter
  let tabs: StandaloneTerminalTabs

  var body: some View {
    VStack(spacing: 0) {
      HStack(spacing: 4) {
        ScrollView(.horizontal) {
          HStack(spacing: 4) {
            ForEach(tabs.tabs) { tab in item(tab) }
          }
        }
        .scrollIndicators(.never)
        .fixedSize(horizontal: false, vertical: true)
        Button("New terminal", systemImage: "plus") { tabs.add() }
          .labelStyle(.iconOnly)
          .buttonStyle(.borderless)
          .help("New terminal")
      }
      .padding(.horizontal, 10)
      .padding(.vertical, 4)
      Divider()
      if let tab = tabs.selected {
        TerminalScreen(clusterId: nil, tabId: tab.id, center: center)
          .id(tab.id)
      } else {
        Color.clear.frame(maxWidth: .infinity, maxHeight: .infinity)
      }
    }
    // Also after the sidecar connects, when the page is already open.
    .task(id: center.shell?.connectionGeneration) { await tabs.load() }
  }

  private func item(_ tab: StandaloneTerminalTabs.Tab) -> some View {
    let isSelected = tabs.selected?.id == tab.id
    return HStack(spacing: 4) {
      Button(tab.title) { tabs.select(tab.id) }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
      Button("Close terminal", systemImage: "xmark") {
        TerminalSessions.shared.close(clusterId: nil, tabId: tab.id)
        tabs.close(tab.id)
      }
      .labelStyle(.iconOnly)
      .font(.caption)
      .buttonStyle(.borderless)
      .help("Close terminal")
    }
    .padding(.horizontal, 10)
    .padding(.vertical, 4)
    .background(.quaternary.opacity(isSelected ? 1 : 0), in: .capsule)
  }
}
