/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation
import SidecarClient

/// What a terminal asks main to run, as the query of the shell web socket (`TerminalApiQuery`).
/// Nothing here builds a command: main validates the names and passes them to `kubectl` as arguments.
enum TerminalQuery {
  /// The parameters of the shell of a tab, without the shell token. `stored` is what the tab keeps.
  static func items(tabId: String, stored: [String: JSONValue] = [:], standalone: Bool = false) -> [(String, String)] {
    var items = [("id", tabId)]
    if standalone { return items + [("type", "standalone")] }
    if let node = stored["node"]?.stringValue, !node.isEmpty { items.append(("node", node)) }
    if case .object(let target)? = stored["podTerminal"] {
      items.append(("type", target["mode"]?.stringValue == "attach" ? "pod-attach" : "pod-exec"))
      items.append(("namespace", target["namespace"]?.stringValue ?? ""))
      items.append(("pod", target["pod"]?.stringValue ?? ""))
      if let container = target["container"]?.stringValue, !container.isEmpty { items.append(("container", container)) }
      if target["windows"] == .bool(true) { items.append(("os", "windows")) }
    } else if case .object(let spec)? = stored["debugContainer"] {
      items.append(("type", "debug-container"))
      for key in ["namespace", "pod", "podUid", "container", "image", "target"] {
        items.append((key, spec[key]?.stringValue ?? ""))
      }
      if let profile = spec["profile"]?.stringValue, !profile.isEmpty { items.append(("profile", profile)) }
      if case .array(let env)? = spec["env"] { items += env.compactMap(\.stringValue).map { ("env", $0) } }
      if let custom = spec["custom"]?.stringValue, !custom.isEmpty { items.append(("custom", custom)) }
    } else if items.contains(where: { $0.0 == "node" }) {
      items.append(("type", "node"))
    }
    return items
  }

  private static let unreserved: CharacterSet = {
    var set = CharacterSet(charactersIn: "-_.!~*'()")
    set.formUnion(CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789"))
    return set
  }()

  /// `encodeURIComponent`. A `+` must be encoded: main reads a bare one as a space, and the token has them.
  static func encode(_ value: String) -> String {
    value.addingPercentEncoding(withAllowedCharacters: unreserved) ?? ""
  }

  static func path(_ items: [(String, String)]) -> String {
    "/api?" + items.map { "\(encode($0.0))=\(encode($0.1))" }.joined(separator: "&")
  }

  /// The web socket request to the pinned proxy. The `Host` names the cluster to the proxy; a
  /// shell outside of a cluster has none.
  static func request(
    proxy: ProxyClient, clusterId: String?, items: [(String, String)], token: String
  ) throws -> URLRequest {
    var request = try proxy.request(path: path(items + [("shellToken", token)]))
    var components = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)!
    components.scheme = "wss"
    request.url = components.url
    if let clusterId { request.setValue("\(clusterId).renderer.freelens.app", forHTTPHeaderField: "Host") }
    return request
  }

  /// The one-time shell token of main, which arrives as a `Uint8Array` in JSON: `{"0":12,"1":200,…}`.
  static func token(_ answer: JSONValue) -> String? {
    let bytes: [JSONValue]
    switch answer {
    case .array(let values): bytes = values
    case .object(let members): bytes = (0..<members.count).compactMap { members[String($0)] }
    default: return nil
    }
    let data = bytes.compactMap { value in value.intValue.flatMap { UInt8(exactly: $0) } }
    return data.isEmpty || data.count != bytes.count ? nil : Data(data).base64EncodedString()
  }
}
