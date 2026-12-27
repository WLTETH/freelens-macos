/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation

/// What a `freelens://` link asks for.
///
/// The cases follow the handlers of
/// `packages/core/src/renderer/protocol-handler/bind-protocol-add-route-handlers/` and the checks
/// of `packages/core/src/main/protocol-handler/lens-protocol-router-main/`. The matching of the
/// path of a `freelens://app/…` link follows `LensProtocolRouter` in
/// `packages/core/src/common/protocol-handler/router.ts`: an exact match wins, else the most
/// specific route that starts the path, and `/` catches the rest.
public enum DeepLink: Equatable, Sendable {
  /// `/preferences?highlight=<tab>`. Without `highlight` the link does nothing.
  case preferences(highlight: String?)
  /// `/`. A path after the slash is an action this version does not know.
  case root(tail: String?)
  /// `/landing` and `/landing/view/:group/:kind`.
  case catalog(group: String?, kind: String?)
  /// `/cluster`.
  case addCluster
  /// `/entity/:entityId/settings`.
  case entitySettings(entityId: String)
  /// `/cluster/:clusterId`. A deprecated link that Electron still handles.
  case cluster(id: String)
  /// `/cluster/:clusterId/settings`. A deprecated link that Electron still handles.
  case clusterSettings(id: String)
  /// `/extensions`, `/extensions/installed` and `/extensions/marketplace`.
  case extensions(tab: String?)
  /// `/extensions/install/[@publisher/]name?version=<version>`.
  case installExtension(name: String, version: String?)
  /// `freelens://extension/…`, which the handlers of the extensions answer in the sidecar.
  case extensionRoute(url: String)
  /// A link that cannot be routed. The text is the error Electron shows.
  case invalid(error: String)

  /// Reads a link as the router of the main process does.
  public init(_ raw: String) {
    guard let components = URLComponents(string: raw), let scheme = components.scheme else {
      self = .invalid(error: "TypeError: Invalid URL")
      return
    }
    guard scheme.lowercased() == "freelens" else {
      self = .invalid(error: "invalid protocol")
      return
    }
    // Electron compares `URL.host`, which carries the port: `app:1` is not `app`.
    let host = components.port.map { "\(components.host ?? ""):\($0)" } ?? components.host
    switch host {
    case "app":
      self = Self.matchApp(
        path: components.percentEncodedPath, query: components.percentEncodedQuery ?? "")
    case "extension":
      self = .extensionRoute(url: raw)
    default:
      self = .invalid(error: "invalid host")
    }
  }

  // MARK: Route table

  private enum Part {
    case literal(String)
    case parameter(String)
    /// `:LENS_INTERNAL_EXTENSION_PUBLISHER_MATCH(@[A-Za-z0-9_]+)?`
    case publisher
  }

  private struct Route {
    /// The schema as registered. Only the number of its `/` counts, for the most specific match.
    var schema: String
    var parts: [Part]
    var make: @Sendable (Match) -> DeepLink
  }

  private struct Match {
    var parameters: [String: String]
    var search: [String: String]
    var tail: String?
  }

  /// The routes in the order Electron registers them, which decides between two exact matches.
  private static let routes: [Route] = [
    Route(schema: "/preferences", parts: [.literal("preferences")]) { .preferences(highlight: $0.search["highlight"]) },
    Route(schema: "/", parts: []) { .root(tail: $0.tail) },
    Route(schema: "/landing", parts: [.literal("landing")]) { _ in .catalog(group: nil, kind: nil) },
    Route(
      schema: "/landing/view/:group/:kind",
      parts: [.literal("landing"), .literal("view"), .parameter("group"), .parameter("kind")]
    ) { .catalog(group: $0.parameters["group"], kind: $0.parameters["kind"]) },
    Route(schema: "/cluster", parts: [.literal("cluster")]) { _ in .addCluster },
    Route(
      schema: "/entity/:entityId/settings", parts: [.literal("entity"), .parameter("entityId"), .literal("settings")]
    ) { .entitySettings(entityId: $0.parameters["entityId"] ?? "") },
    Route(schema: "/cluster/:clusterId", parts: [.literal("cluster"), .parameter("clusterId")]) {
      .cluster(id: $0.parameters["clusterId"] ?? "")
    },
    Route(
      schema: "/cluster/:clusterId/settings", parts: [.literal("cluster"), .parameter("clusterId"), .literal("settings")]
    ) { .clusterSettings(id: $0.parameters["clusterId"] ?? "") },
    Route(schema: "/extensions", parts: [.literal("extensions")]) { _ in .extensions(tab: nil) },
    Route(schema: "/extensions/installed", parts: [.literal("extensions"), .literal("installed")]) { _ in
      .extensions(tab: "installed")
    },
    Route(schema: "/extensions/marketplace", parts: [.literal("extensions"), .literal("marketplace")]) { _ in
      .extensions(tab: "marketplace")
    },
    Route(
      schema: "/extensions/install/:publisher(@[A-Za-z0-9_]+)?/:name",
      parts: [.literal("extensions"), .literal("install"), .publisher, .parameter("name")]
    ) {
      let name = [$0.parameters["publisher"], $0.parameters["name"]].compactMap { $0 }.joined(separator: "/")
      return .installExtension(name: name, version: $0.search["version"])
    },
  ]

  private static func matchApp(path: String, query: String) -> DeepLink {
    // The segments after the leading slash. A trailing slash adds no segment.
    var segments = path.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
    if segments.first == "" { segments.removeFirst() }
    if segments.last == "" { segments.removeLast() }
    let search = parse(query: query)

    var exact: DeepLink?
    var partial: [(route: Route, link: DeepLink)] = []
    for route in routes {
      guard let (parameters, used) = match(route.parts, segments[...]) else { continue }
      let rest = Array(segments[used...])
      let tail: String? =
        rest.isEmpty ? nil : route.schema == "/" ? rest.joined(separator: "/") : "/" + rest.joined(separator: "/")
      let link = route.make(Match(parameters: parameters, search: search, tail: tail))
      if rest.isEmpty {
        exact = link
        break
      }
      partial.append((route, link))
    }
    if let exact { return exact }

    // The most specific route wins, and `/` only when nothing else does. A tie keeps the first.
    let specific = partial.enumerated().sorted { a, b in
      let (x, y) = (a.element.route, b.element.route)
      if x.schema == "/" { return false }
      if y.schema == "/" { return true }
      let (nx, ny) = (x.schema.split(separator: "/", omittingEmptySubsequences: false).count,
        y.schema.split(separator: "/", omittingEmptySubsequences: false).count)
      return nx != ny ? nx > ny : a.offset < b.offset
    }
    return specific.first?.element.link ?? .root(tail: nil)
  }

  /// Matches the start of `segments`, with backtracking for the optional publisher. Returns the
  /// parameters and the number of segments used.
  private static func match(_ parts: [Part], _ segments: ArraySlice<String>) -> ([String: String], Int)? {
    guard let first = parts.first else { return ([:], 0) }
    let rest = Array(parts.dropFirst())

    func continued(_ consumed: Int, adding parameters: [String: String]) -> ([String: String], Int)? {
      guard let (more, used) = match(rest, segments.dropFirst(consumed)) else { return nil }
      return (parameters.merging(more) { $1 }, consumed + used)
    }

    switch first {
    case .literal(let text):
      guard let segment = segments.first, segment.lowercased() == text.lowercased() else { return nil }
      return continued(1, adding: [:])
    case .parameter(let name):
      guard let segment = segments.first, !segment.isEmpty else { return nil }
      return continued(1, adding: [name: segment])
    case .publisher:
      if let segment = segments.first, segment.wholeMatch(of: /@[A-Za-z0-9_]+/) != nil,
        let found = continued(1, adding: ["publisher": segment])
      {
        return found
      }
      return continued(0, adding: [:])
    }
  }

  /// The pairs of a query as `URLSearchParams` reads them: `+` is a space, and the last of a
  /// repeated name wins.
  private static func parse(query: String) -> [String: String] {
    var result: [String: String] = [:]
    for pair in query.split(separator: "&") {
      let parts = pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
      let decode = { (text: Substring) in
        text.replacingOccurrences(of: "+", with: " ").removingPercentEncoding ?? String(text)
      }
      result[decode(parts[0])] = parts.count > 1 ? decode(parts[1]) : ""
    }
    return result
  }
}
