/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation

/// The unit conversions of `packages/utility-features/utilities`, which the models use for
/// capacities and requests.
public enum KubeQuantity {
  private static let bytesPattern = try! NSRegularExpression(
    pattern: #"(?<value>[0-9]+(\.[0-9]*)?)(?<suffix>(B|[KMGTPE]iB?))?"#)

  /// `unitsToBytes`: `512Mi` is 536870912. The TypeScript pattern is not anchored and takes no
  /// suffix other than `B`, `Ki`, `Mi`, ... (with or without `B`), so `129M` is 129; a value
  /// with no number is `nil` where the TypeScript gives `NaN`.
  public static func bytes(_ value: String) -> Double? {
    let range = NSRange(value.startIndex..., in: value)
    guard let match = bytesPattern.firstMatch(in: value, range: range),
      let numberRange = Range(match.range(withName: "value"), in: value),
      let number = Double(value[numberRange])
    else { return nil }

    guard let suffixRange = Range(match.range(withName: "suffix"), in: value) else { return number }
    var suffix = String(value[suffixRange])
    if !suffix.hasSuffix("B") { suffix += "B" }
    let magnitudes: [String: Double] = [
      "B": 1, "KiB": 1024, "MiB": 1024 * 1024, "GiB": pow(1024, 3), "TiB": pow(1024, 4),
      "PiB": pow(1024, 5), "EiB": pow(1024, 6),
    ]
    guard let magnitude = magnitudes[suffix] else { return nil }
    // `parseInt((value * magnitude).toFixed(1))`
    return ((number * magnitude * 10).rounded() / 10).rounded(.towardZero)
  }

  /// `cpuUnitsToNumber`: `500m` is 0.5. `nil` for a value the TypeScript pattern does not match
  /// or whose unit it does not know (`Ki`).
  public static func cpuCores(_ value: String) -> Double? {
    let pattern = #"^([+-]?[0-9.]+(e[-+]?[0-9]+)?)([EinumkKMGTP]*)$"#
    guard let regex = try? NSRegularExpression(pattern: pattern),
      let match = regex.firstMatch(in: value, range: NSRange(value.startIndex..., in: value)),
      let digitsRange = Range(match.range(at: 1), in: value),
      let unitRange = Range(match.range(at: 3), in: value)
    else { return nil }

    let scales: [String: Double] = [
      "n": 1e-9, "u": 1e-6, "m": 1e-3, "": 1, "k": 1e3, "M": 1e6, "G": 1e9, "P": 1e12, "T": 1e15, "E": 1e18,
    ]
    guard let scale = scales[String(value[unitRange])], let digits = parseFloat(value[digitsRange]) else { return nil }
    return digits * scale
  }

  /// `parseFloat`: the longest numeric prefix.
  private static func parseFloat(_ text: Substring) -> Double? {
    var end = text.endIndex
    while end > text.startIndex {
      if let number = Double(text[text.startIndex..<end]) { return number }
      end = text.index(before: end)
    }
    return nil
  }
}
