/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation
import Testing

@testable import KubeKit

/// The expected texts are the output of `formatDuration` of `packages/utility-features/utilities`
/// for the same input.
@Suite struct KubeDurationTests {
  static let typescript: [(Double, Bool, String)] = [
    (-5000.0, true, "0s"),
    (-1.0, true, "0s"),
    (0.0, true, "0s"),
    (1.0, true, "0s"),
    (3.0, true, "0s"),
    (999.0, true, "0s"),
    (1000.0, true, "1s"),
    (8000.0, true, "8s"),
    (119000.0, true, "119s"),
    (120000.0, true, "2m"),
    (121000.0, true, "2m1s"),
    (300000.0, true, "5m"),
    (599000.0, true, "9m59s"),
    (600000.0, true, "10m"),
    (5700000.0, true, "95m"),
    (10740000.0, true, "179m"),
    (10799000.0, true, "179m"),
    (10800000.0, true, "3h"),
    (22520000.0, true, "6h15m"),
    (28740000.0, true, "7h59m"),
    (28800000.0, true, "8h"),
    (29700000.0, true, "8h"),
    (100800000.0, true, "28h"),
    (172740000.0, true, "47h"),
    (172800000.0, true, "2d"),
    (518520000.0, true, "6d"),
    (687600000.0, true, "7d23h"),
    (691200000.0, true, "8d"),
    (709620000.0, true, "8d"),
    (34575300000.0, true, "400d"),
    (62985600000.0, true, "729d"),
    (63072000000.0, true, "730d"),
    (63158400000.0, true, "2y"),
    (63113904000.0, true, "2y29d"),
    (159148800000.0, true, "5y15d"),
    (246672000000.0, true, "7y24d"),
    (252288000000.0, true, "7y28d"),
    (317520000000.0, true, "10y"),
    (3153600000000.0, true, "99y"),
    (-5000.0, false, "0s"),
    (-1.0, false, "0s"),
    (0.0, false, "0s"),
    (1.0, false, "0s"),
    (3.0, false, "0s"),
    (999.0, false, "0s"),
    (1000.0, false, "1s"),
    (8000.0, false, "8s"),
    (119000.0, false, "119s"),
    (120000.0, false, "2m"),
    (121000.0, false, "2m 1s"),
    (300000.0, false, "5m"),
    (599000.0, false, "9m 59s"),
    (600000.0, false, "10m"),
    (5700000.0, false, "95m"),
    (10740000.0, false, "179m"),
    (10799000.0, false, "179m 59s"),
    (10800000.0, false, "3h"),
    (22520000.0, false, "6h 15m"),
    (28740000.0, false, "7h 59m"),
    (28800000.0, false, "8h"),
    (29700000.0, false, "8h 15m"),
    (100800000.0, false, "28h"),
    (172740000.0, false, "47h 59m"),
    (172800000.0, false, "2d"),
    (518520000.0, false, "6d 2m"),
    (687600000.0, false, "7d 23h"),
    (691200000.0, false, "8d"),
    (709620000.0, false, "8d 5h 7m"),
    (34575300000.0, false, "400d 4h 15m"),
    (62985600000.0, false, "729d"),
    (63072000000.0, false, "730d"),
    (63158400000.0, false, "2y"),
    (63113904000.0, false, "2y 29d 11h 38m"),
    (159148800000.0, false, "5y 15d"),
    (246672000000.0, false, "7y 24d"),
    (252288000000.0, false, "7y 28d"),
    (317520000000.0, false, "10y 22d"),
    (3153600000000.0, false, "99y 6d"),
  ]

  @Test(arguments: typescript) func matchesTheTypeScript(_ row: (Double, Bool, String)) {
    #expect(KubeDuration.format(milliseconds: row.0, compact: row.1) == row.2)
  }

  @Test func aDurationThatIsNotANumberIsZero() {
    #expect(KubeDuration.format(milliseconds: .nan) == "0s")
    #expect(KubeDuration.format(milliseconds: -.infinity) == "0s")
  }

  @Test func theAgeIsTheDurationSinceTheCreation() {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    let created = ISO8601DateFormatter().string(from: now.addingTimeInterval(-(6 * 3600 + 15 * 60 + 20)))
    #expect(KubeAge.text(creationTimestamp: created, now: now) == "6h15m")
    #expect(KubeAge.text(creationTimestamp: created, now: now, compact: false) == "6h 15m")
    #expect(KubeAge.text(creationTimestamp: nil, now: now) == "<unknown>")
  }

  @Test func getAgeGivesTextOrMilliseconds() {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    let created = ISO8601DateFormatter().string(from: now.addingTimeInterval(-90))
    #expect(KubeAge.getAge(creationTimestamp: created, now: now) == .text("90s"))
    #expect(KubeAge.getAge(creationTimestamp: created, now: now, humanize: false) == .milliseconds(90_000))
    #expect(KubeAge.getAge(creationTimestamp: nil, now: now, humanize: false) == .milliseconds(0))
    #expect(KubeAge.getAge(creationTimestamp: nil, now: now) == .text("0s"))
  }

  @Test func relativeTimePicksTheUnitAsTheTypeScriptDoes() {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    let english = Locale(identifier: "en_US")
    #expect(KubeAge.relativeTime(of: now.addingTimeInterval(-3 * 3600), now: now, locale: english) == "3 hours ago")
    #expect(KubeAge.relativeTime(of: now.addingTimeInterval(-3 * 86400), now: now, locale: english) == "3 days ago")
    #expect(KubeAge.relativeTime(of: now.addingTimeInterval(2 * 60), now: now, locale: english) == "in 2 minutes")
    #expect(KubeAge.relativeTime(of: now.addingTimeInterval(-86400), now: now, locale: english) == "yesterday")
  }
}
