/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation
import Testing

@testable import AppFeatures
@testable import SidecarClient

@Suite("Helm models")
struct HelmModelTests {
  @Test("The charts fixture gives the newest chart of each name")
  func decodesCharts() throws {
    let sample = try HelmFixtures.sample("charts")
    let charts = HelmChart.latest(fromTable: sample.response["response"] ?? .null)
    #expect(!charts.isEmpty)
    let nginx = try #require(charts.first { $0.name == "nginx" })
    #expect(nginx.repo == "bitnami")
    #expect(nginx.fullName == "bitnami/nginx")
    #expect(nginx.version == "18.2.4")
  }

  @Test("The versions fixture gives every version")
  func decodesVersions() throws {
    let sample = try HelmFixtures.sample("chart-versions")
    let versions = HelmChart.versions(from: sample.response["response"] ?? .null)
    #expect(versions.count >= 2)
    #expect(versions.allSatisfy { $0.name == "nginx" })
  }

  @Test("The releases fixture gives the rows")
  func decodesReleases() throws {
    let sample = try HelmFixtures.sample("releases")
    guard case .array(let rows)? = sample.response["response"] else { throw HelmError("no rows") }
    let releases = rows.compactMap(HelmRelease.init(json:))
    #expect(releases.map(\.id) == ["default/web", "data/cache"])
    #expect(releases[0].revisionNumber == 2)
    #expect(releases[0].version == "18.2.4")
    #expect(releases[0].chartName() == "nginx")
    #expect(releases[0].chartName(withVersion: true) == "nginx-18.2.4")
    #expect(releases[1].statusTitle == "Pending-install")
  }

  @Test("The release fixture gives the notes and the objects it made")
  func decodesDetails() throws {
    let sample = try HelmFixtures.sample("release")
    let details = try #require(HelmReleaseDetails(json: sample.response["response"] ?? .null))
    #expect(details.release.name == "web")
    #expect(details.notes.hasPrefix("NGINX is running."))
    #expect(details.groups.contains { $0.kind == "Service" })
  }

  @Test("A chart without a name is left out")
  func dropsInvalidChart() {
    #expect(HelmChart(json: ["apiVersion": "v2", "version": "1", "repo": "r"]) == nil)
  }

  @Test("The version of a release is the part after the last dash")
  func releaseVersion() {
    #expect(HelmRelease(name: "a", namespace: "n", chart: "my-chart-1.2.3").version == "1.2.3")
    #expect(HelmRelease(name: "a", namespace: "n", chart: "my-chart-v1.2.3-rc.1").version == "v1.2.3-rc.1")
    #expect(HelmRelease(name: "a", namespace: "n", chart: "my-chart-1.2.3").chartName() == "my-chart")
  }

  @Test("The time of Helm parses, and a later one counts fewer milliseconds since")
  func updatedDate() throws {
    let release = HelmRelease(name: "a", namespace: "n", updated: "2026-11-18 07:00:00.654321 +0100 CET")
    let date = try #require(release.updatedDate)
    #expect(abs(date.timeIntervalSince1970 - 1_794_981_600.654) < 0.001)
    #expect(HelmRelease(name: "b", namespace: "n", updated: "").updatedDate == nil)
  }

  @Test("The updated time of main, RFC 3339 with a fraction of one to nine digits, parses")
  func updatedFromMain() throws {
    let base = 1_794_981_600.0  // 2026-11-18T06:00:00Z
    for (text, fraction) in [
      ("2026-11-18T07:00:00+01:00", 0.0), ("2026-11-18T06:00:00.1Z", 0.1),
      ("2026-11-18T07:00:00.654321+01:00", 0.654321), ("2026-11-18T06:00:00.123456789Z", 0.123456789),
    ] {
      let date = try #require(HelmRelease(name: "a", namespace: "n", updated: text).updatedDate, "\(text)")
      #expect(abs(date.timeIntervalSince1970 - (base + fraction)) < 0.001, "\(text)")
    }
  }

  @Test("Every release of the fixtures has an updated time that parses")
  func fixtureTimes() throws {
    let sample = try HelmFixtures.sample("releases")
    guard case .array(let rows)? = sample.response["response"] else { throw HelmError("no rows") }
    for row in rows {
      #expect(HelmRelease(json: row)?.updatedDate != nil)
    }
  }

  @Test("Versions sort newest first, prereleases before their release")
  func semverOrder() {
    let sorted = HelmSemver.sortedNewestFirst(["1.0.0", "2.0.0-rc.1", "2.0.0", "1.10.0", "1.9.0", "junk"]) { $0 }
    #expect(sorted == ["2.0.0", "2.0.0-rc.1", "1.10.0", "1.9.0", "1.0.0", "junk"])
  }

  @Test("The Markdown of a readme splits into blocks")
  func markdownBlocks() {
    let blocks = HelmMarkdown.blocks(from: "# Title\n\nSome *text*.\n\n- one\n- two\n\n```\ncode\n```\n")
    #expect(blocks.first?.kind == .heading(1))
    #expect(blocks.contains { $0.kind == .paragraph })
    #expect(blocks.filter { if case .listItem = $0.kind { true } else { false } }.count == 2)
    #expect(blocks.contains { $0.kind == .code })
  }

  @Test("Only an http or https image that is no SVG shows")
  func chartIcon() {
    #expect(HelmChartIconView.isValidImage("https://x.test/a.png"))
    #expect(!HelmChartIconView.isValidImage("https://x.test/a.svg"))
    #expect(!HelmChartIconView.isValidImage("file:///a.png"))
    #expect(!HelmChartIconView.isValidImage(nil))
  }

  @Test("The routes carry the chart and the release in their path")
  func routes() {
    #expect(HelmRoutes.chart(repo: "bitnami", name: "nginx") == "/helm/charts/bitnami/nginx")
    #expect(HelmRoutes.parameters(of: "/helm/charts/bitnami/nginx", after: HelmRoutes.charts) == ["bitnami", "nginx"])
    #expect(HelmRoutes.parameters(of: "/helm/releases", after: HelmRoutes.releases).isEmpty)
    let path = HelmRoutes.release(namespace: "a b", name: "x/y")
    #expect(HelmRoutes.parameters(of: path, after: HelmRoutes.releases) == ["a b", "x/y"])
  }

  @MainActor
  @Test("The two Helm pages are registered")
  func registered() {
    let paths = ClusterResourcePages.all.flatMap { $0 }.flatMap(\.pages).map(\.path)
    #expect(paths.contains("/helm/charts"))
    #expect(paths.contains("/helm/releases"))
  }
}
