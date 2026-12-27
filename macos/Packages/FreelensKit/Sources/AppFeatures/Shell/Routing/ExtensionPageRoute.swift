/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation

/// A page that an extension registers, at the path the Electron app gives it:
/// `/extension/<extension>[/<page>][?<query>]`, as `getExtensionPageUrl` builds it. A global page
/// has this path in the root frame; a cluster page has it in the frame of its cluster.
public struct ExtensionPageRoute: Hashable, Sendable {
  /// The name of the extension as its path has it: without "@", with "--" for "/".
  public var extensionId: String
  /// The ID of the page, or `nil` for the default page of the extension.
  public var pageId: String?
  /// The parameters of the page, in their order.
  public var query: [URLQueryItem]

  public init(extensionId: String, pageId: String? = nil, query: [URLQueryItem] = []) {
    self.extensionId = extensionId
    self.pageId = pageId?.isEmpty == true ? nil : pageId
    self.query = query
  }

  /// The route of a page of the extension named `name`, such as `@freelensapp/example`.
  public init(extensionName name: String, pageId: String? = nil, query: [URLQueryItem] = []) {
    self.init(extensionId: Self.sanitized(name), pageId: pageId, query: query)
  }

  /// The route of a path such as `/extension/freelensapp--example/details?name=x`, or `nil` when
  /// the path is not that of an extension page. Repeated slashes count as one, as
  /// `getSanitizedPath` makes them.
  public init?(path: String) {
    // `//extension` would otherwise parse as a host. The query keeps its slashes.
    let end = path.firstIndex { $0 == "?" || $0 == "#" } ?? path.endIndex
    let path = String(path[..<end]).replacing(/\/{2,}/, with: "/") + path[end...]
    guard let components = URLComponents(string: path) else { return nil }
    let parts = components.percentEncodedPath.split(separator: "/", omittingEmptySubsequences: true).map {
      String($0).removingPercentEncoding ?? String($0)
    }
    guard parts.count >= 2, parts[0] == "extension" else { return nil }
    self.init(
      extensionId: parts[1],
      pageId: parts.count > 2 ? parts[2...].joined(separator: "/") : nil,
      query: components.queryItems ?? [])
  }

  /// The path of the page, with its query.
  public var path: String {
    var components = URLComponents()
    let segments = ["extension", extensionId] + (pageId?.split(separator: "/").map(String.init) ?? [])
    components.percentEncodedPath =
      "/"
      + segments.map {
        $0.addingPercentEncoding(withAllowedCharacters: Self.segmentAllowed) ?? $0
      }.joined(separator: "/")
    if !query.isEmpty {
      components.queryItems = query
    }
    return components.string ?? components.percentEncodedPath
  }

  /// The name of an extension as its path has it, as `sanitizeExtensionName` makes it.
  public static func sanitized(_ name: String) -> String {
    name.replacingOccurrences(of: "@", with: "").replacingOccurrences(of: "/", with: "--")
  }

  private static let segmentAllowed: CharacterSet = {
    var allowed = CharacterSet.urlPathAllowed
    allowed.remove(charactersIn: "/")
    return allowed
  }()
}
