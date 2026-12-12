/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation

/// Builds confirmation messages with the names in bold.
public struct MessageBuilder {
  public private(set) var message = AttributedString()

  public init() {}

  public mutating func plain(_ text: String) {
    message += AttributedString(text)
  }

  public mutating func bold(_ text: String) {
    var part = AttributedString(text)
    part.inlinePresentationIntent = .stronglyEmphasized
    message += part
  }
}

public enum RemoveMessage {
  static let visibleNamesCount = 5

  /// "Remove item **a**?" for one item, and "Remove **7** items **a, b, c, d, e**, and **2** more?"
  /// for more, as the list asks before it removes the selected items.
  public static func make(names: [String]) -> AttributedString {
    var builder = MessageBuilder()
    let shown = names.prefix(visibleNamesCount).joined(separator: ", ")
    if names.count <= 1 {
      builder.plain("Remove item ")
      builder.bold(shown)
      builder.plain("?")
      return builder.message
    }
    builder.plain("Remove ")
    builder.bold(String(names.count))
    builder.plain(" items ")
    builder.bold(shown)
    let tail = names.count - visibleNamesCount
    if tail > 0 {
      builder.plain(", and ")
      builder.bold(String(tail))
      builder.plain(" more")
    }
    builder.plain("?")
    return builder.message
  }
}
