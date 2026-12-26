/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation
import SidecarClient
import SwiftUI

/// What a feature adds to the dock: one kind of tab. See `README.md` in this folder.
@MainActor
public struct DockTabKind {
  /// The `kind` of the stored tab (`TabKind` of the Electron app).
  public var kind: String
  public var systemImage: String
  /// Which tabs of the kind are this one's, when several registrations share a `kind`.
  public var matches: (DockTab) -> Bool
  /// The item of the "New tab" menu, for a kind that the user can create there.
  public var newTab: DockNewTabItem?
  public var content: (DockTab, DockContext) -> AnyView
  /// A control in the tab of the tab bar, such as the restart of a terminal.
  public var accessory: ((DockTab, DockContext) -> AnyView)?
  /// The question to ask before the user closes a tab; `nil` closes it at once.
  public var confirmClose: (DockTab, DockContext) -> DockCloseConfirmation?
  /// Runs after a tab is closed, to end what it runs and to drop its data.
  public var onClose: (DockTab, DockContext) -> Void
  /// `false` for a saved tab that cannot be shown any more.
  public var isValid: @MainActor (DockTab, DockContext) async -> Bool
  /// Runs when a cluster disconnects. The Electron app removes the frame of the cluster then, which
  /// ends what its tabs run; the tabs stay.
  public var onDisconnect: (_ clusterId: String) -> Void
  /// Runs once at the start of the app, for the actions that open a tab of the kind.
  public var install: (DockCenter) -> Void

  public init<Content: View>(
    kind: String, systemImage: String, matches: @escaping (DockTab) -> Bool = { _ in true },
    newTab: DockNewTabItem? = nil, @ViewBuilder content: @escaping (DockTab, DockContext) -> Content,
    accessory: ((DockTab, DockContext) -> AnyView)? = nil,
    confirmClose: @escaping (DockTab, DockContext) -> DockCloseConfirmation? = { _, _ in nil },
    onClose: @escaping (DockTab, DockContext) -> Void = { _, _ in },
    isValid: @escaping @MainActor (DockTab, DockContext) async -> Bool = { _, _ in true },
    onDisconnect: @escaping (String) -> Void = { _ in },
    install: @escaping (DockCenter) -> Void = { _ in }
  ) {
    self.kind = kind
    self.systemImage = systemImage
    self.matches = matches
    self.newTab = newTab
    self.content = { AnyView(content($0, $1)) }
    self.accessory = accessory
    self.confirmClose = confirmClose
    self.onClose = onClose
    self.isValid = isValid
    self.onDisconnect = onDisconnect
    self.install = install
  }
}

public struct DockNewTabItem {
  public var title: String
  public var systemImage: String
  /// The place in the menu: the smaller number comes first.
  public var orderNumber: Int
  public var create: @MainActor (DockContext) -> Void

  public init(title: String, systemImage: String, orderNumber: Int, create: @escaping @MainActor (DockContext) -> Void) {
    self.title = title
    self.systemImage = systemImage
    self.orderNumber = orderNumber
    self.create = create
  }
}

public struct DockCloseConfirmation {
  public var message: AttributedString
  public var labelOk: String

  public init(message: AttributedString, labelOk: String) {
    self.message = message
    self.labelOk = labelOk
  }
}

/// What a tab works with: the dock of its cluster, and the cluster.
@MainActor
public struct DockContext {
  public let dock: DockStore
  public let center: DockCenter

  public var clusterId: String { dock.clusterId }
  public var session: ClusterSession? { center.frame?.session(for: clusterId) }
  public var resources: ClusterResources? { center.resources }
  public var shell: ShellModel? { center.shell }
  /// The local storage of the cluster, for the data of the tabs of a kind.
  public var storage: FrameStorage { center.storage(for: clusterId) }
}
