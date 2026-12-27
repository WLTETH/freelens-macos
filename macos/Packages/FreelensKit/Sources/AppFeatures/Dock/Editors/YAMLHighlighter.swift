/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import AppKit

/// Colours the keys, strings, numbers and comments of YAML, a line at a time.
enum YAMLHighlighter {
  private static func pattern(_ text: String) -> NSRegularExpression {
    // The patterns are constants; one that does not compile is a programming error.
    try! NSRegularExpression(pattern: text, options: .anchorsMatchLines)
  }

  /// The colour of the first group of each pattern; a later one wins over an earlier one.
  private static let rules: [(NSRegularExpression, NSColor)] = [
    (pattern(#"(?::|^[ \t]*-)[ \t]+(true|false|null|~|[-+]?[0-9][0-9.eE+-]*)[ \t]*(?=#|$)"#), .systemPurple),
    (pattern(#"(?::|^[ \t]*-)[ \t]+("(?:[^"\\\n]|\\.)*"|'(?:[^'\n]|'')*')"#), .systemRed),
    (pattern(#"^[ \t]*(?:- )*([^\s#'"\[{][^\n]*?|"[^"\n]*"|'[^'\n]*')(?=:(?:[ \t]|$))"#), .systemBlue),
    (pattern(#"^(---|\.\.\.)"#), .systemOrange),
    (pattern(#"(?:^|[ \t])(#[^"'\n]*)$"#), .secondaryLabelColor),
  ]

  /// Colours the lines of `range`.
  static func highlight(_ storage: NSTextStorage, in range: NSRange) {
    let lines = (storage.string as NSString).lineRange(for: range)
    storage.addAttribute(.foregroundColor, value: NSColor.textColor, range: lines)
    for (rule, color) in rules {
      rule.enumerateMatches(in: storage.string, range: lines) { match, _, _ in
        guard let found = match?.range(at: 1), found.location != NSNotFound else { return }
        storage.addAttribute(.foregroundColor, value: color, range: found)
      }
    }
  }
}
