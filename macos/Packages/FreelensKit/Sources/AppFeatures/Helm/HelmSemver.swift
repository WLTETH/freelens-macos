/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation

/// The ordering of `sortBySemverVersion`: versions as `verkit.coerce(..., { loose: true })` reads them,
/// newest first. A version that is no version at all comes after the ones that are, and two of them
/// compare as texts.
enum HelmSemver {
  struct Version: Equatable {
    var numbers: [Int]
    var prerelease: [String]
  }

  private static let expression = try! NSRegularExpression(
    pattern: #"(\d+)(?:\.(\d+))?(?:\.(\d+))?(?:-([0-9A-Za-z.-]+))?"#)

  /// The first version in the text, as `coerce` finds it.
  static func coerce(_ text: String) -> Version? {
    let range = NSRange(text.startIndex..., in: text)
    guard let match = expression.firstMatch(in: text, range: range) else { return nil }
    func group(_ index: Int) -> String? { Range(match.range(at: index), in: text).map { String(text[$0]) } }
    let numbers = (1...3).map { group($0).flatMap { Int($0) } ?? 0 }
    let prerelease = group(4)?.split(separator: ".").map(String.init) ?? []
    return Version(numbers: numbers, prerelease: prerelease)
  }

  /// Orders two versions ascending, as semver does.
  static func compare(_ left: Version, _ right: Version) -> ComparisonResult {
    for (a, b) in zip(left.numbers, right.numbers) where a != b {
      return a < b ? .orderedAscending : .orderedDescending
    }
    switch (left.prerelease.isEmpty, right.prerelease.isEmpty) {
    case (true, true): return .orderedSame
    case (true, false): return .orderedDescending
    case (false, true): return .orderedAscending
    case (false, false): break
    }
    for (a, b) in zip(left.prerelease, right.prerelease) where a != b {
      switch (Int(a), Int(b)) {
      case (let x?, let y?): return x < y ? .orderedAscending : .orderedDescending
      case (_?, nil): return .orderedAscending
      case (nil, _?): return .orderedDescending
      case (nil, nil): return a < b ? .orderedAscending : .orderedDescending
      }
    }
    let difference = left.prerelease.count - right.prerelease.count
    return difference == 0 ? .orderedSame : difference < 0 ? .orderedAscending : .orderedDescending
  }

  /// The items with the newest version first. The sort is stable.
  static func sortedNewestFirst<T>(_ items: [T], version: (T) -> String) -> [T] {
    items.enumerated().map { (index: $0.offset, item: $0.element, version: coerce(version($0.element))) }
      .sorted { left, right in
        switch (left.version, right.version) {
        case (let a?, let b?):
          let order = compare(b, a)
          return order == .orderedSame ? left.index < right.index : order == .orderedAscending
        case (nil, _?): return false
        case (_?, nil): return true
        case (nil, nil):
          let a = version(left.item), b = version(right.item)
          return a == b ? left.index < right.index : a.compare(b, options: .numeric) == .orderedAscending
        }
      }.map(\.item)
  }
}
