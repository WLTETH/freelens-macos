/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation
import Observation
import SidecarClient

/// The dock of one cluster (`DockStore` of the Electron app): its tabs, the selected one, its height
/// and whether it is open, saved per cluster.
@MainActor
@Observable
public final class DockStore {
  public let clusterId: String
  private var state = DockState()
  /// The dock covers the whole frame. It is not saved.
  public private(set) var fullSize = false
  /// The height the tab content may have at most, from the size of the frame.
  private(set) var maxHeight = Double.greatestFiniteMagnitude
  /// The keyboard focus is in the dock, so that its shortcuts work.
  var isFocused = false
  /// Grows when the dock is to take the keyboard focus, as when a tab is created.
  private(set) var focusRequest = 0
  /// The tab under the pointer, for a middle click.
  @ObservationIgnored var hoveredTabId: String?

  @ObservationIgnored weak var center: DockCenter?
  @ObservationIgnored private let persistence: any DockPersistence
  @ObservationIgnored private(set) var isLoaded = false
  @ObservationIgnored private var loading: Task<Void, Never>?
  @ObservationIgnored private var beforeLoad: [(inout DockState) -> Void] = []
  @ObservationIgnored private var saving: Task<Void, Never>?
  @ObservationIgnored private var isDirty = false

  init(clusterId: String, persistence: any DockPersistence) {
    self.clusterId = clusterId
    self.persistence = persistence
  }

  public var context: DockContext? { center.map { DockContext(dock: self, center: $0) } }

  // MARK: Reading

  public var tabs: [DockTab] { state.tabs }
  public var isOpen: Bool { state.isOpen }
  public var height: Double { state.height }
  /// The height to show: the saved one, within the frame.
  var shownHeight: Double { min(state.height, maxHeight) }

  public var selectedTabId: String? {
    if let id = state.selectedTabId, !id.isEmpty { return id }
    return state.tabs.first?.id
  }

  public var selectedTab: DockTab? { tab(selectedTabId) }

  public func tab(_ id: String?) -> DockTab? { state.tabs.first { $0.id == id } }

  // MARK: Loading and saving

  /// Loads the saved state once. What happened before the state arrived is applied to it again. A
  /// state that cannot be read is tried again at the next call.
  public func load() async {
    if isLoaded { return }
    if let loading { return await loading.value }
    let task = Task {
      defer { loading = nil }
      guard let saved = await persistence.load() else { return }
      var next = saved.map(DockState.init(stored:)) ?? DockState()
      // Asked before the state shows, so that an invalid tab never does.
      let invalid = await invalidTabs(next.tabs)
      for change in beforeLoad { change(&next) }
      let changed = !beforeLoad.isEmpty
      beforeLoad = []
      state = next
      isLoaded = true
      for id in invalid { closeTab(id) }
      if changed { save() }
    }
    loading = task
    await task.value
  }

  /// `tabDataValidator`: a tab whose data is gone does not come back.
  private func invalidTabs(_ tabs: [DockTab]) async -> [String] {
    guard let context else { return [] }
    var invalid: [String] = []
    for tab in tabs where await context.center.kind(for: tab)?.isValid(tab, context) == false {
      invalid.append(tab.id)
    }
    return invalid
  }

  private func change(saving save: Bool = true, _ change: @escaping (inout DockState) -> Void) {
    change(&state)
    if !isLoaded {
      beforeLoad.append(change)
    } else if save {
      self.save()
    }
  }

  /// Saves the latest state. A state equal to the default is removed, as the storage helper does.
  private func save() {
    guard isLoaded else { return }
    isDirty = true
    guard saving == nil else { return }
    saving = Task {
      while isDirty {
        isDirty = false
        // `nil` alone would be the JSON `null`.
        await persistence.save(state == DockState() ? Optional<JSONValue>.none : state.stored)
      }
      saving = nil
    }
  }

  /// Waits for the saves that are under way.
  func flush() async { await saving?.value }

  // MARK: Tabs

  /// `createTab`: adds a tab, numbers its title when the kind has one already, selects it and opens
  /// the dock.
  @discardableResult
  public func createTab(
    kind: String, title: String? = nil, id: String = UUID().uuidString.lowercased(), pinned: Bool = false,
    extra: [String: JSONValue] = [:], addNumber: Bool = true
  ) -> DockTab {
    var title = title ?? kind
    if addNumber {
      let number = newTabNumber(kind)
      if number > 1 { title += " (\(number))" }
    }
    let tab = DockTab(id: id, kind: kind, title: title, pinned: pinned, extra: extra)
    change { state in
      state.tabs.append(tab)
      state.selectedTabId = tab.id
      state.isOpen = true
    }
    focusRequest += 1
    return tab
  }

  /// The first number that no title of the tabs of the kind has; a title without one counts as 1.
  private func newTabNumber(_ kind: String) -> Int {
    let numbers = Set(
      tabs.filter { $0.kind == kind }.map { tab in
        let digits = tab.title.drop { !($0.isASCII && $0.isNumber) }.prefix { $0.isASCII && $0.isNumber }
        let number = Int(digits) ?? 0
        return number == 0 ? 1 : number
      })
    var number = 1
    while numbers.contains(number) { number += 1 }
    return number
  }

  /// Closes a tab without asking; a pinned one stays. Closing the last tab minimises the dock.
  public func closeTab(_ id: String) {
    guard let tab = tab(id), !tab.pinned, let index = tabs.firstIndex(of: tab) else { return }
    let wasSelected = selectedTabId == id
    change { state in
      state.tabs.removeAll { $0.id == id }
      guard wasSelected else { return }
      if state.tabs.isEmpty {
        state.selectedTabId = nil
        state.isOpen = false
      } else {
        state.selectedTabId = state.tabs[min(index, state.tabs.count - 1)].id
      }
    }
    if hoveredTabId == id { hoveredTabId = nil }
    if let context { context.center.kind(for: tab)?.onClose(tab, context) }
  }

  /// Closes the tabs that the user asked to close: a kind may ask to confirm it first.
  public func requestClose(_ ids: [String]) {
    let confirmations = ids.map { id in
      tab(id).flatMap { tab in context.flatMap { $0.center.kind(for: tab)?.confirmClose(tab, $0) } }
    }
    guard let center, confirmations.contains(where: { $0 != nil }) else {
      for id in ids { closeTab(id) }
      return
    }
    Task {
      for (id, confirmation) in zip(ids, confirmations) {
        if let confirmation, tab(id)?.pinned == false {
          guard
            await center.confirm.confirm(
              message: confirmation.message, labelOk: confirmation.labelOk, okRole: .destructive)
          else { continue }
        }
        closeTab(id)
      }
    }
  }

  public func requestClose(_ id: String) { requestClose([id]) }
  public func closeAllTabs() { requestClose(tabs.map(\.id)) }
  public func closeOtherTabs(_ id: String) { requestClose(tabs.map(\.id).filter { $0 != id }) }

  public func closeTabsToTheLeft(_ id: String) {
    requestClose(Array(tabs.map(\.id).prefix { $0 != id }))
  }

  public func closeTabsToTheRight(_ id: String) {
    requestClose(Array(tabs.map(\.id).drop { $0 != id }.dropFirst()))
  }

  public func renameTab(_ id: String, title: String) {
    change { state in
      if let index = state.tabs.firstIndex(where: { $0.id == id }) { state.tabs[index].title = title }
    }
  }

  public func selectTab(_ id: String) {
    guard tab(id) != nil else { return }
    change { $0.selectedTabId = id }
  }

  /// A click on a tab: the selected one does nothing, as in the Electron app; another one is
  /// selected and opens the dock.
  func activate(_ id: String) {
    guard id != selectedTabId else { return }
    selectTab(id)
    open()
  }

  /// Ctrl+. and Ctrl+,: the next or previous tab, without going round.
  func selectNeighbour(_ offset: Int) {
    guard let selected = selectedTab, let index = tabs.firstIndex(of: selected),
      tabs.indices.contains(index + offset)
    else { return }
    selectTab(tabs[index + offset].id)
    open()
  }

  // MARK: Size

  public func open(fullSize: Bool? = nil) {
    change { $0.isOpen = true }
    if let fullSize { self.fullSize = fullSize }
  }

  /// Minimises the dock.
  public func close() { change { $0.isOpen = false } }

  public func toggle() { isOpen ? close() : open() }

  public func toggleFillSize() {
    if !isOpen { open() }
    fullSize.toggle()
  }

  private func clamped(_ height: Double) -> Double {
    max(DockState.minHeight, min(height == 0 ? DockState.minHeight : height, maxHeight))
  }

  /// Sets the height within the limits. A drag saves once, at its end.
  public func setHeight(_ height: Double, saving: Bool = true) {
    let height = clamped(height)
    change(saving: saving) { $0.height = height }
  }

  func endResize() { save() }

  /// One drag step of the resize edge: below the minimum the dock minimises.
  func resize(to extent: Double) {
    if extent < DockState.minHeight {
      close()
    } else if !isOpen {
      open()
    }
    setHeight(extent, saving: false)
  }

  /// The frame changed its size: `adjustHeight` keeps the height within it. The first size only sets
  /// the limit.
  func setMaxHeight(_ value: Double) {
    let isResize = maxHeight != .greatestFiniteMagnitude
    maxHeight = max(value, DockState.minHeight)
    if isResize, isLoaded, clamped(height) != height { setHeight(height) }
  }
}
