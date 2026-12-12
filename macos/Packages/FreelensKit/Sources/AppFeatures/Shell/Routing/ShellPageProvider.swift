/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import SwiftUI

/// A feature that shows the pages of some routes. Each feature registers one with
/// `ShellModel.pageProviders`.
@MainActor
public protocol ShellPageProvider {
  /// The content of the page of `route`, or `nil` when the feature does not show it.
  func content(for route: ShellRoute, model: ShellModel) -> AnyView?
  /// The sidebar of the page of `route`, or `nil` for none. The cluster sidebar shows for a
  /// cluster route when no feature gives one.
  func sidebar(for route: ShellRoute, model: ShellModel) -> AnyView?
}

extension ShellPageProvider {
  public func sidebar(for route: ShellRoute, model: ShellModel) -> AnyView? { nil }
}
