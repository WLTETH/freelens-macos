/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import SidecarClient

/// The channels of the Electron main process that the preferences use.
enum PreferencesChannels {
  /// The core store of the preferences.
  static let userStore = "lens-user-store"
  /// The paths of the app, such as `userData` (`appPathsChannel`).
  static let appPaths = "app-paths"
  /// What is at a path: a file, a directory, or nothing (`pathKindChannel`).
  static let pathKind = "path-kind"
  /// The shell a terminal starts for a setting (`lookUpTerminalShellChannel`).
  static let lookUpTerminalShell = "look-up-terminal-shell"
  /// The themes of the themes directory, at once and on each change.
  static let initialImportedThemes = "initial-imported-themes"
  static let importedThemesUpdate = "imported-themes-update"
  static let importTheme = "import-theme"
  static let exportTheme = "export-theme"
  static let removeTheme = "remove-theme"
  /// The Helm repositories (`common/helm/*-channel.ts`).
  static let activeHelmRepositories = "get-helm-active-list-repositories"
  static let addHelmRepository = "add-helm-repository-channel"
  static let removeHelmRepository = "remove-helm-repository-channel"
  /// Downloads JSON through main (`downloadJsonChannel`).
  static let downloadJson = "download-json-channel"
}

/// A Helm repository (`HelmRepo`).
public struct HelmRepository: Equatable, Sendable, Identifiable {
  public var name: String
  public var url: String
  public var cacheFilePath = ""
  public var caFile = ""
  public var certFile = ""
  public var insecureSkipTlsVerify = false
  public var keyFile = ""
  public var username = ""
  public var password = ""
  /// What else main sent for the repository, kept for the requests that name it.
  var extra: [String: JSONValue] = [:]

  public var id: String { name }

  public init(name: String = "", url: String = "") {
    self.name = name
    self.url = url
  }

  init?(json: JSONValue) {
    guard case .object(var members) = json, let name = members.removeValue(forKey: "name")?.stringValue else {
      return nil
    }
    self.name = name
    url = members.removeValue(forKey: "url")?.stringValue ?? ""
    cacheFilePath = members.removeValue(forKey: "cacheFilePath")?.stringValue ?? ""
    caFile = members.removeValue(forKey: "caFile")?.stringValue ?? ""
    certFile = members.removeValue(forKey: "certFile")?.stringValue ?? ""
    keyFile = members.removeValue(forKey: "keyFile")?.stringValue ?? ""
    username = members.removeValue(forKey: "username")?.stringValue ?? ""
    password = members.removeValue(forKey: "password")?.stringValue ?? ""
    if case .bool(let skip)? = members.removeValue(forKey: "insecureSkipTlsVerify") {
      insecureSkipTlsVerify = skip
    }
    extra = members
  }

  var json: JSONValue {
    var members = extra
    members["name"] = .string(name)
    members["url"] = .string(url)
    members["cacheFilePath"] = .string(cacheFilePath)
    members["caFile"] = .string(caFile)
    members["certFile"] = .string(certFile)
    members["keyFile"] = .string(keyFile)
    members["username"] = .string(username)
    members["password"] = .string(password)
    members["insecureSkipTlsVerify"] = .bool(insecureSkipTlsVerify)
    return .object(members)
  }

  /// The public repositories of an Artifact Hub search, one per name, by name
  /// (`request-public-helm-repositories.injectable.ts`).
  static func publicRepositories(fromSearch response: JSONValue) -> [HelmRepository] {
    guard case .array(let items)? = response["data"] else { return [] }
    var order: [String] = []
    var byName: [String: HelmRepository] = [:]
    for item in items {
      guard let repo = item["attributes"]?["repo"], let name = repo["name"]?.stringValue else { continue }
      if byName[name] == nil { order.append(name) }
      var repository = HelmRepository(name: name, url: repo["url"]?.stringValue ?? "")
      repository.extra = [:]
      byName[name] = repository
    }
    return order.compactMap { byName[$0] }.sorted { $0.name < $1.name }
  }

  /// The address of the Artifact Hub search for the public repositories.
  static let publicSearchUrl = "https://hub.helm.sh/api/chartsvc/v1/charts/search?q="
}

/// What a request channel of `Result` type answered.
enum ChannelResult {
  case success(JSONValue)
  case failure(String)

  init(_ answer: JSONValue) {
    if answer["callWasSuccessful"] == .bool(true) {
      self = .success(answer["response"] ?? .null)
    } else {
      self = .failure(Self.describe(answer["error"]))
    }
  }

  static func describe(_ error: JSONValue?) -> String {
    switch error {
    case .string(let text)?: text
    case .object?: error?["message"]?.stringValue ?? "unknown error"
    default: "unknown error"
    }
  }
}
