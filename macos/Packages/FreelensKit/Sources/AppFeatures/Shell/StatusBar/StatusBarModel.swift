/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import SwiftUI

/// The color of the status bar, which extensions set (`setStatusBarStatus`).
public enum StatusBarStatus: String, Sendable {
  case `default`
  case warning
  case error
}

/// An item of the status bar. Extensions register them; the Electron app has no built-in item.
public struct StatusBarItem: Identifiable {
  public enum Position: Sendable {
    case left
    case right
  }

  public var id: String
  public var position: Position
  /// The extension that registered the item.
  public var origin: String?
  public var isVisible: Bool
  public var content: @MainActor () -> AnyView

  public init(
    id: String, position: Position = .right, origin: String? = nil, isVisible: Bool = true,
    @ViewBuilder content: @escaping @MainActor () -> some View
  ) {
    self.id = id
    self.position = position
    self.origin = origin
    self.isVisible = isVisible
    self.content = { AnyView(content()) }
  }
}

public enum StatusBarLayout {
  /// The visible items of each side. The items on the right are reversed, so that the first one
  /// registered is closest to the corner, as `status-bar-items.injectable.tsx` places them.
  public static func sides(of items: [StatusBarItem]) -> (left: [StatusBarItem], right: [StatusBarItem]) {
    let visible = items.filter(\.isVisible)
    return (visible.filter { $0.position == .left }, visible.filter { $0.position == .right }.reversed())
  }
}

/// An item of the top bar. Extensions register them; the Electron app shows them after Home, Back
/// and Forward.
public struct TopBarItem: Identifiable {
  public var id: String
  public var orderNumber: Double
  public var isShown: Bool
  public var content: @MainActor () -> AnyView

  public init(
    id: String, orderNumber: Double, isShown: Bool = true, @ViewBuilder content: @escaping @MainActor () -> some View
  ) {
    self.id = id
    self.orderNumber = orderNumber
    self.isShown = isShown
    self.content = { AnyView(content()) }
  }
}
