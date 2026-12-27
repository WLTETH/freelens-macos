/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import AppKit
import DesignSystem
import Foundation
import Observation
import SidecarClient
import SwiftUI
import os

/// An item of the list of the welcome page, as `WelcomeMenuRegistration`.
public struct WelcomeMenuItem: Identifiable {
  public let id = UUID()
  public var title: String
  /// The name of a Material icon.
  public var icon: String
  public var action: @MainActor () -> Void

  public init(title: String, icon: String, action: @escaping @MainActor () -> Void) {
    self.title = title
    self.icon = icon
    self.action = action
  }
}

/// The welcome page: the logo, a greeting, and a list of places to start, which extensions extend.
/// Each time the page opens, it tells about a newer release when there is one.
@MainActor
@Observable
public final class WelcomeFeature {
  public let shell: ShellModel
  /// The items that extensions add after the built-in ones, as their `welcomeMenus`.
  public var extensionItems: [WelcomeMenuItem] = []

  static let productName = "Freelens"
  static let discussionsURL = URL(string: "https://github.com/freelensapp/freelens/discussions")!
  static let releasesURL = URL(string: "https://github.com/freelensapp/freelens/releases")!
  private static let logger = Logger(subsystem: "app.freelens", category: "Welcome")

  public init(shell: ShellModel) {
    self.shell = shell
    shell.pageProviders.append(WelcomePageProvider(feature: self))
  }

  /// Browse Clusters in Catalog, Open a Terminal and Extensions Marketplace, then the items of
  /// extensions.
  public var menuItems: [WelcomeMenuItem] {
    let navigator = shell.navigator
    return [
      WelcomeMenuItem(title: "Browse Clusters in Catalog", icon: "view_list") {
        navigator.navigate(to: .catalog(group: "entity.k8slens.dev", kind: "KubernetesCluster"))
      },
      WelcomeMenuItem(title: "Open a Terminal", icon: "terminal") {
        navigator.navigate(to: .terminal)
      },
      WelcomeMenuItem(title: "Extensions Marketplace", icon: "storefront") {
        navigator.navigate(to: .extensions(tab: "marketplace"))
      },
    ] + extensionItems
  }

  /// `newVersionNotification`: asks main for the latest release, and shows a notification when it
  /// is newer than this one.
  func checkForNewVersion() async {
    guard let messaging = shell.messaging else { return }
    let latest: String?
    let current: String?
    do {
      latest = try await messaging.request("get-latest-version-channel", payload: .null).stringValue
      current = try await messaging.request("build-version", payload: .null).stringValue
    } catch {
      Self.logger.error("Failed to check latest version: \(String(describing: error), privacy: .public)")
      return
    }
    guard let latest, let current, SemanticVersion.isGreater(latest, than: current) else { return }
    shell.notifications.showInfo(
      "\(Self.productName) v\(latest) is available! Open the release notes to learn more.",
      actions: [
        NotificationAction("Release Notes") { [shell] in shell.openURL(Self.releasesURL) }
      ])
  }
}

/// Shows the welcome page for the welcome route.
@MainActor
struct WelcomePageProvider: ShellPageProvider {
  let feature: WelcomeFeature

  func content(for route: ShellRoute, model: ShellModel) -> AnyView? {
    guard case .welcome = route else { return nil }
    return AnyView(WelcomeView(feature: feature))
  }
}

/// Compares versions as `verkit.isGreaterThan` does, by the precedence of semantic versioning.
enum SemanticVersion {
  /// Whether `left` comes after `right`. A version that does not parse is never greater.
  static func isGreater(_ left: String, than right: String) -> Bool {
    guard let left = parse(left), let right = parse(right) else { return false }
    if left.core != right.core {
      return left.core.lexicographicallyPrecedes(right.core) == false
    }
    switch (left.prerelease.isEmpty, right.prerelease.isEmpty) {
    case (true, true): return false
    case (true, false): return true
    case (false, true): return false
    case (false, false): return comparePrerelease(left.prerelease, right.prerelease) == .orderedDescending
    }
  }

  private static func parse(_ text: String) -> (core: [Int], prerelease: [String])? {
    var text = Substring(text.trimmingCharacters(in: .whitespaces))
    if text.first == "v" || text.first == "=" { text = text.dropFirst() }
    let withoutBuild = text.split(separator: "+", maxSplits: 1, omittingEmptySubsequences: false)[0]
    let parts = withoutBuild.split(separator: "-", maxSplits: 1, omittingEmptySubsequences: false)
    let core = parts[0].split(separator: ".", omittingEmptySubsequences: false).map { Int($0) }
    guard core.count == 3, core.allSatisfy({ $0 != nil }) else { return nil }
    let prerelease = parts.count > 1 ? parts[1].split(separator: ".").map(String.init) : []
    return (core.compactMap { $0 }, prerelease)
  }

  private static func comparePrerelease(_ left: [String], _ right: [String]) -> ComparisonResult {
    for (a, b) in zip(left, right) where a != b {
      switch (Int(a), Int(b)) {
      case (let x?, let y?): return x < y ? .orderedAscending : .orderedDescending
      case (.some, nil): return .orderedAscending
      case (nil, .some): return .orderedDescending
      case (nil, nil): return a < b ? .orderedAscending : .orderedDescending
      }
    }
    return left.count == right.count ? .orderedSame : (left.count < right.count ? .orderedAscending : .orderedDescending)
  }
}
