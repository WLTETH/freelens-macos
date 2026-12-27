/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation
import SidecarClient

/// What `path-kind` of main answers (`PathKindAnswer`).
public enum PathKindAnswer: Equatable, Sendable {
  case kind(String)
  case failure(message: String, code: String?)

  init?(json: JSONValue) {
    if let kind = json["kind"]?.stringValue {
      self = .kind(kind)
    } else if let message = json["error"]?.stringValue {
      self = .failure(message: message, code: json["code"]?.stringValue)
    } else {
      return nil
    }
  }

  /// Whether something exists at the path (`isExistingPath`).
  public var isExisting: Bool {
    if case .kind(let kind) = self { kind != "missing" } else { false }
  }
}

/// The checks of the settings fields, as the Electron app makes them.
public enum SettingRules {
  /// The text `validateDirectory` gives when the path is not a directory, to follow
  /// "Your changes were not saved because ". `nil` for a directory.
  public static func directoryError(for answer: PathKindAnswer?) -> String? {
    guard let answer else { return "of an unknown error, please try again." }
    switch answer {
    case .failure(let message, let code):
      return code.flatMap { humanReadableErrors[$0] } ?? "of an error: \(message)"
    case .kind("directory"):
      return nil
    case .kind("missing"):
      return humanReadableErrors["ENOENT"]
    case .kind(let kind):
      return "the provided path is \(userReadableFileTypes[kind] ?? kind) and not a directory."
    }
  }

  private static let humanReadableErrors: [String: String] = [
    "ENOENT": "the provided path does not exist.",
    "EACCES": "search permissions is denied for one of the directories in the prefix of the provided path.",
    "ELOOP":
      "the provided path is a sym-link which points to a chain of sym-links that is too long to resolve. Perhaps it is cyclic.",
    "ENAMETOOLONG": "the pathname is too long to be used.",
    "ENOTDIR": "a prefix of the provided path is not a directory.",
  ]

  private static let userReadableFileTypes: [String: String] = [
    "file": "a file", "fifo": "a pipe", "socket": "a socket", "block-device": "a block device",
    "character-device": "a character device",
  ]

  /// `resolveTilde`: only `~` and `~/` count; a longer path is kept as typed.
  public static func resolveTilde(_ path: String, home: String = NSHomeDirectory()) -> String {
    if path == "~" { return home }
    if path == "~/" { return home + "/" }
    return path
  }

  /// The `systemNames` validator of the namespace field: lowercase DNS labels separated by dots,
  /// and lists of them separated by commas.
  public static func isSystemNames(_ value: String) -> Bool {
    value.wholeMatch(of: systemNamesMatcher) != nil
  }

  private static var systemNamesMatcher: Regex<(Substring, Substring?, Substring?, Substring?, Substring?, Substring?, Substring?, Substring?)> {
    /[a-z0-9]([-a-z0-9]*[a-z0-9])?(\.[a-z0-9]([-a-z0-9]*[a-z0-9])?)*(,[a-z0-9]([-a-z0-9]*[a-z0-9])?(\.[a-z0-9]([-a-z0-9]*[a-z0-9])?)*)*/
  }

  public static let systemNamesMessage =
    "A System Name must be lowercase DNS labels separated by dots. DNS labels are alphanumerics and dashes enclosed by alphanumerics."

  /// JavaScript's `parseInt(text) || 0`: the integer at the start of the text, or 0.
  public static func parseIntOrZero(_ text: String) -> Int {
    var rest = Substring(text.drop { $0.isWhitespace })
    var negative = false
    if let sign = rest.first, sign == "-" || sign == "+" {
      negative = sign == "-"
      rest = rest.dropFirst()
    }
    let run = rest.prefix { $0.isASCII && $0.isNumber }
    guard !run.isEmpty, let value = Int(run) else { return 0 }
    return negative ? -value : value
  }

  /// `sanitizePrefix`: a prefix starts with one slash, or is empty.
  public static func sanitizePrefix(_ prefix: String) -> String {
    if prefix.isEmpty { return "" }
    return prefix.hasPrefix("/") ? prefix : "/" + prefix
  }
}

/// The values of the Prometheus fields, and what they save, as `parsePrometheusPath` does.
public struct PrometheusFormValues: Equatable, Sendable {
  public var path = ""
  public var customPrefix = ""
  public var useHttps = false
  public var directUrl = ""
  public var bearerToken = ""

  public init() {}

  public init(saved: PrometheusAddress?) {
    guard let saved else { return }
    path = !saved.namespace.isEmpty && !saved.service.isEmpty ? "\(saved.namespace)/\(saved.service):\(saved.port)" : ""
    customPrefix = saved.prefix
    useHttps = saved.https ?? false
    directUrl = saved.directUrl ?? ""
    bearerToken = saved.bearerToken ?? ""
  }

  /// The address to save, or `nil` to clear it.
  public func address(isOpenShift: Bool) -> PrometheusAddress? {
    let prefix = SettingRules.sanitizePrefix(customPrefix)
    if isOpenShift, !directUrl.isEmpty {
      return build(parts: Self.parts(of: path), prefix: prefix)
    }
    guard !path.isEmpty else { return nil }
    let parts = Self.parts(of: path)
    guard parts.count == 3, !parts[0].isEmpty, !parts[1].isEmpty, !parts[2].isEmpty else { return nil }
    return build(parts: parts, prefix: prefix)
  }

  /// `path.split(/\/|:/, 3)`: the first three pieces, empty ones included.
  static func parts(of path: String) -> [String] {
    guard !path.isEmpty else { return [] }
    let pieces = path.split(omittingEmptySubsequences: false) { $0 == "/" || $0 == ":" }
    return pieces.prefix(3).map(String.init)
  }

  private func build(parts: [String], prefix: String) -> PrometheusAddress {
    func part(_ index: Int) -> String { index < parts.count ? parts[index] : "" }
    return PrometheusAddress(
      namespace: part(0), service: part(1), port: SettingRules.parseIntOrZero(part(2)), prefix: prefix,
      https: useHttps, directUrl: directUrl.isEmpty ? nil : directUrl,
      bearerToken: bearerToken.isEmpty ? nil : bearerToken)
  }
}
