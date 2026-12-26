/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation
import SidecarClient

/// A maintainer of a chart.
public struct HelmChartMaintainer: Hashable, Sendable {
  public var name: String
  public var email: String?
  public var url: String?

  /// `name<email>` as the details show it. The Electron app lists only the maintainers that have an
  /// email, because its schema strips the others from the list; this one lists them all.
  public var title: String {
    guard let email, !email.isEmpty else { return name }
    return "\(name)<\(email)>"
  }
}

/// A version of a chart in a repository (`HelmChart` of `helm-charts.api.ts`).
public struct HelmChart: Identifiable, Hashable, Sendable {
  public var apiVersion: String
  public var name: String
  public var version: String
  public var repo: String
  public var created: String
  public var description: String
  public var appVersion: String?
  public var digest: String?
  public var home: String?
  public var icon: String?
  public var keywords: [String]
  public var maintainers: [HelmChartMaintainer]
  public var deprecated: Bool

  /// `getId()`.
  public var id: String {
    "\(repo):\(apiVersion)/\(name)@\(appVersion ?? "")\(digest.map { "+\($0)" } ?? "")"
  }

  /// `getFullName()`: the repository and the chart, as `bitnami/nginx`.
  public var fullName: String { "\(repo)/\(name)" }

  init(
    apiVersion: String = "v2", name: String, version: String, repo: String, created: String = "",
    description: String = "", appVersion: String? = nil, digest: String? = nil, home: String? = nil,
    icon: String? = nil, keywords: [String] = [], maintainers: [HelmChartMaintainer] = [], deprecated: Bool = false
  ) {
    self.apiVersion = apiVersion
    self.name = name
    self.version = version
    self.repo = repo
    self.created = created
    self.description = description
    self.appVersion = appVersion
    self.digest = digest
    self.home = home
    self.icon = icon
    self.keywords = keywords
    self.maintainers = maintainers
    self.deprecated = deprecated
  }

  /// A chart from the cache of a repository. It needs the same fields as the validator of
  /// `HelmChart.create`: the API version, the name, the version and the repository. A chart without
  /// them is left out, as the Electron app logs and drops it.
  init?(json: JSONValue) {
    guard let apiVersion = json["apiVersion"]?.stringValue, let name = json["name"]?.stringValue,
      let version = json["version"]?.stringValue, let repo = json["repo"]?.stringValue
    else { return nil }
    self.init(
      apiVersion: apiVersion, name: name, version: version, repo: repo, created: json["created"]?.stringValue ?? "",
      description: json["description"]?.stringValue ?? "", appVersion: json["appVersion"]?.stringValue,
      digest: json["digest"]?.stringValue, home: json["home"]?.stringValue, icon: json["icon"]?.stringValue,
      keywords: Self.strings(json["keywords"]), maintainers: Self.maintainers(json["maintainers"]),
      deprecated: json["deprecated"] == .bool(true))
  }

  private static func strings(_ value: JSONValue?) -> [String] {
    guard case .array(let items)? = value else { return [] }
    return items.compactMap(\.stringValue)
  }

  private static func maintainers(_ value: JSONValue?) -> [HelmChartMaintainer] {
    guard case .array(let items)? = value else { return [] }
    return items.compactMap { item in
      item["name"]?.stringValue.map {
        HelmChartMaintainer(name: $0, email: item["email"]?.stringValue, url: item["url"]?.stringValue)
      }
    }
  }

  /// The charts `GET /v2/charts` lists: the latest version of each chart of each repository
  /// (`requestHelmCharts` takes the first of each list of versions). The order of the repositories
  /// and the charts is alphabetical, as the answer is an unordered table here.
  public static func latest(fromTable table: JSONValue) -> [HelmChart] {
    guard case .object(let repositories) = table else { return [] }
    return repositories.keys.sorted().flatMap { repository -> [HelmChart] in
      guard case .object(let charts)? = repositories[repository] else { return [] }
      return charts.keys.sorted().compactMap { name in
        guard case .array(let versions)? = charts[name] else { return nil }
        return versions.first.flatMap(HelmChart.init(json:))
      }
    }
  }

  /// The versions of one chart, as `GET /v2/charts/:repo/:chart/versions` lists them.
  public static func versions(from list: JSONValue) -> [HelmChart] {
    guard case .array(let items) = list else { return [] }
    return items.compactMap(HelmChart.init(json:))
  }
}

/// A row of the list of releases (`ListedHelmRelease` and `toHelmRelease`).
public struct HelmRelease: Identifiable, Hashable, Sendable {
  public var name: String
  public var namespace: String
  public var revision: String
  public var updated: String
  public var status: String
  /// The chart with its version, as Helm lists it: `nginx-18.2.4`.
  public var chart: String
  public var appVersion: String

  public init(
    name: String, namespace: String, revision: String = "1", updated: String = "", status: String = "deployed",
    chart: String = "", appVersion: String = ""
  ) {
    self.name = name
    self.namespace = namespace
    self.revision = revision
    self.updated = updated
    self.status = status
    self.chart = chart
    self.appVersion = appVersion
  }

  init?(json: JSONValue) {
    guard let name = json["name"]?.stringValue, let namespace = json["namespace"]?.stringValue else { return nil }
    self.init(
      name: name, namespace: namespace, revision: json["revision"]?.stringValue ?? "",
      updated: json["updated"]?.stringValue ?? "", status: json["status"]?.stringValue ?? "",
      chart: json["chart"]?.stringValue ?? "", appVersion: json["app_version"]?.stringValue ?? "")
  }

  /// `getId()`.
  public var id: String { "\(namespace)/\(name)" }

  /// `getRevision()`: `parseInt`, which reads the digits at the start and gives 0 for none.
  public var revisionNumber: Int {
    let digits = revision.drop { $0 == " " }.prefix { $0.isASCII && $0.isNumber }
    return Int(digits) ?? 0
  }

  /// `getStatus()`: the status with its first letter in capitals and the rest in small ones.
  public var statusTitle: String {
    guard let first = status.first else { return "" }
    return first.uppercased() + status.dropFirst().lowercased()
  }

  /// `getVersion()`: the version in the name of the chart, or an empty text.
  public var version: String {
    let range = NSRange(chart.startIndex..., in: chart)
    guard let match = Self.versionExpression.firstMatch(in: chart, range: range),
      let found = Range(match.range, in: chart)
    else { return "" }
    return String(chart[found])
  }

  private static let versionExpression = try! NSRegularExpression(pattern: #"(?<=-)(v?\d+)[^-].*$"#)

  /// `getChart()`: the name of the chart, with its version when `withVersion` is set.
  public func chartName(withVersion: Bool = false) -> String {
    let version = version
    guard !withVersion, !version.isEmpty, let range = chart.range(of: "-\(version)") else { return chart }
    return chart.replacingCharacters(in: range, with: "")
  }

  /// The time of the last change. Main sends `info.last_deployed`, which is RFC 3339 with fractions of
  /// a second: `2026-11-18T07:00:00.654321+01:00`. The text of `helm ls`, `2019-11-26 10:58:09.123 +0300
  /// MSK`, also parses; the time zone name at the end is left out, as `getUpdated` does.
  public var updatedDate: Date? { Self.parseUpdated(updated) }

  static func parseUpdated(_ text: String) -> Date? {
    let range = NSRange(text.startIndex..., in: text)
    guard let match = updatedExpression.firstMatch(in: text, range: range) else {
      return HelmRelease.parseRevisionDate(text)
    }
    func group(_ index: Int) -> String? { Range(match.range(at: index), in: text).map { String(text[$0]) } }
    guard let year = group(1).flatMap(Int.init), let month = group(2).flatMap(Int.init),
      let day = group(3).flatMap(Int.init), let hour = group(4).flatMap(Int.init),
      let minute = group(5).flatMap(Int.init), let second = group(6).flatMap(Int.init),
      let sign = group(8), let offsetHours = group(9).flatMap(Int.init), let offsetMinutes = group(10).flatMap(Int.init)
    else { return nil }
    var calendar = Calendar(identifier: .gregorian)
    let offset = (offsetHours * 3600 + offsetMinutes * 60) * (sign == "-" ? -1 : 1)
    guard let zone = TimeZone(secondsFromGMT: offset) else { return nil }
    calendar.timeZone = zone
    var fraction = 0.0
    if let digits = group(7), let value = Double("0.\(digits)") { fraction = value }
    guard
      let date = calendar.date(
        from: DateComponents(
          timeZone: zone, year: year, month: month, day: day, hour: hour, minute: minute, second: second))
    else { return nil }
    return date.addingTimeInterval(fraction)
  }

  private static let updatedExpression = try! NSRegularExpression(
    pattern: #"^(\d{4})-(\d{2})-(\d{2}) (\d{2}):(\d{2}):(\d{2})(?:\.(\d+))? ([+-])(\d{2})(\d{2})"#)

  /// How long ago the release changed, in milliseconds (`getUpdated(false, false)`), which the
  /// Updated column sorts by. A text that is no date counts as now.
  public func millisecondsSinceUpdate(now: Date = Date()) -> Double {
    guard let updatedDate else { return 0 }
    return now.timeIntervalSince(updatedDate) * 1000
  }
}

/// One revision of a release (`HelmReleaseRevision`).
public struct HelmReleaseRevision: Identifiable, Hashable, Sendable {
  public var revision: Int
  public var updated: String
  public var status: String
  public var chart: String
  public var appVersion: String
  public var description: String

  public var id: Int { revision }

  public init(
    revision: Int, updated: String = "", status: String = "", chart: String = "", appVersion: String = "",
    description: String = ""
  ) {
    self.revision = revision
    self.updated = updated
    self.status = status
    self.chart = chart
    self.appVersion = appVersion
    self.description = description
  }

  init?(json: JSONValue) {
    guard let revision = json["revision"]?.intValue else { return nil }
    self.init(
      revision: revision, updated: json["updated"]?.stringValue ?? "", status: json["status"]?.stringValue ?? "",
      chart: json["chart"]?.stringValue ?? "", appVersion: json["app_version"]?.stringValue ?? "",
      description: json["description"]?.stringValue ?? "")
  }

  /// The text of a choice in the rollback dialog: `2 - nginx-18.2.4 - 1.27.2, updated: 18/11/2026, 07:00:00`.
  public func title(timeZone: TimeZone = .current, locale: Locale = .current) -> String {
    let date = HelmRelease.parseRevisionDate(updated)
    var text = "\(revision) - \(chart) - \(appVersion), updated: "
    guard let date else { return text + "Invalid Date" }
    text += date.formatted(
      Date.FormatStyle(date: .numeric, time: .standard, locale: locale, timeZone: timeZone))
    return text
  }
}

extension HelmRelease {
  /// The `updated` of a revision is RFC 3339 with nanoseconds: `2026-11-18T07:00:00.654321+01:00`.
  static func parseRevisionDate(_ text: String) -> Date? {
    let plain = ISO8601DateFormatter()
    if let date = plain.date(from: text) { return date }
    let fractional = ISO8601DateFormatter()
    fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    if let date = fractional.date(from: text) { return date }
    // Helm writes one to nine digits of a second (Go drops trailing zeros), where the formatter takes
    // three: cut or pad the fraction, and add what the cut leaves out back.
    guard let match = text.firstMatch(of: /\.(\d+)/) else { return nil }
    let digits = String(match.output.1)
    let milliseconds = String((digits + "000").prefix(3))
    let rest = Double("0." + digits.dropFirst(3)) ?? 0
    let normalised = text.replacingCharacters(in: match.range, with: "." + milliseconds)
    return fractional.date(from: normalised).map { $0.addingTimeInterval(rest / 1000) }
  }
}

/// An object a release made, as the details list it.
public struct HelmReleaseResource: Hashable, Sendable {
  public var kind: String
  public var apiVersion: String
  public var name: String
  public var namespace: String?
  public var uid: String?

  init?(json: JSONValue) {
    guard let kind = json["kind"]?.stringValue, let name = json["metadata"]?["name"]?.stringValue else { return nil }
    self.kind = kind
    apiVersion = json["apiVersion"]?.stringValue ?? ""
    self.name = name
    namespace = json["metadata"]?["namespace"]?.stringValue
    uid = json["metadata"]?["uid"]?.stringValue
  }

  init(kind: String, apiVersion: String, name: String, namespace: String? = nil, uid: String? = nil) {
    self.kind = kind
    self.apiVersion = apiVersion
    self.name = name
    self.namespace = namespace
    self.uid = uid
  }
}

/// The resources of one kind in the details of a release (`MinimalResourceGroup`).
public struct HelmReleaseResourceGroup: Hashable, Sendable, Identifiable {
  public var kind: String
  public var isNamespaced: Bool
  public var resources: [HelmReleaseResource]
  public var id: String { kind }
}

/// A release with its notes and the objects it made (`HelmReleaseDataWithResources`).
public struct HelmReleaseDetails: Hashable, Sendable {
  public var release: HelmRelease
  public var notes: String
  public var resources: [HelmReleaseResource]

  init?(json: JSONValue) {
    guard let listed = json["listed"].flatMap(HelmRelease.init(json:)) else { return nil }
    release = listed
    notes = json["info"]?["notes"]?.stringValue ?? ""
    if case .array(let items)? = json["resources"] {
      resources = items.compactMap(HelmReleaseResource.init(json:))
    } else {
      resources = []
    }
  }

  init(release: HelmRelease, notes: String = "", resources: [HelmReleaseResource] = []) {
    self.release = release
    self.notes = notes
    self.resources = resources
  }

  /// `groupedResources`: the resources by kind, in the order the kinds first appear.
  public var groups: [HelmReleaseResourceGroup] {
    var order: [String] = []
    var byKind: [String: [HelmReleaseResource]] = [:]
    for resource in resources {
      if byKind[resource.kind] == nil { order.append(resource.kind) }
      byKind[resource.kind, default: []].append(resource)
    }
    return order.map { kind in
      let items = byKind[kind] ?? []
      return HelmReleaseResourceGroup(
        kind: kind, isNamespaced: items.contains { !($0.namespace ?? "").isEmpty }, resources: items)
    }
  }
}

/// What Helm said after an install or an upgrade.
public struct HelmReleaseUpdate: Hashable, Sendable {
  public var log: String
  public var name: String
  public var namespace: String

  init?(json: JSONValue) {
    guard let name = json["release"]?["name"]?.stringValue, let namespace = json["release"]?["namespace"]?.stringValue
    else { return nil }
    log = json["log"]?.stringValue ?? ""
    self.name = name
    self.namespace = namespace
  }

  public init(log: String, name: String, namespace: String) {
    self.log = log
    self.name = name
    self.namespace = namespace
  }
}
