/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import AppKit

/// The colours that terminal escape sequences give a line, as ansi_up shows them.
enum ANSIText {
  enum Color: Equatable {
    case palette(Int)
    case rgb(Int, Int, Int)
  }

  struct Style: Equatable {
    var foreground: Color?
    var background: Color?
    var bold = false
    var underline = false
  }

  struct Run: Equatable {
    var text: String
    var style: Style
  }

  /// The line cut in pieces of one style each, without the sequences.
  static func runs(_ line: String) -> [Run] {
    guard line.utf8.contains(0x1B) else { return [Run(text: line, style: Style())] }
    var runs: [Run] = []
    var style = Style()
    var text = String.UnicodeScalarView()
    var scalars = line.unicodeScalars[...]
    func flush() {
      if !text.isEmpty { runs.append(Run(text: String(text), style: style)) }
      text = String.UnicodeScalarView()
    }
    while let scalar = scalars.popFirst() {
      guard scalar == "\u{1B}" else {
        text.append(scalar)
        continue
      }
      switch scalars.popFirst() {
      case "[":
        var parameters = ""
        var final: Unicode.Scalar?
        while let next = scalars.popFirst() {
          if (0x40...0x7E).contains(next.value) {
            final = next
            break
          }
          parameters.unicodeScalars.append(next)
        }
        if final == "m" {
          flush()
          apply(parameters.split(separator: ";", omittingEmptySubsequences: false).map { Int($0) ?? 0 }, to: &style)
        }
      case "]":
        // An operating system command ends with a bell or ESC \.
        while let next = scalars.popFirst(), next != "\u{07}" {
          if next == "\u{1B}" {
            _ = scalars.popFirst()
            break
          }
        }
      default: break
      }
    }
    flush()
    return runs
  }

  static func plain(_ line: String) -> String {
    line.utf8.contains(0x1B) ? runs(line).map(\.text).joined() : line
  }

  private static func apply(_ codes: [Int], to style: inout Style) {
    var codes = codes[...]
    while let code = codes.popFirst() {
      switch code {
      case 0: style = Style()
      case 1: style.bold = true
      case 4: style.underline = true
      case 22: style.bold = false
      case 24: style.underline = false
      case 30...37: style.foreground = .palette(code - 30)
      case 39: style.foreground = nil
      case 40...47: style.background = .palette(code - 40)
      case 49: style.background = nil
      case 90...97: style.foreground = .palette(code - 90 + 8)
      case 100...107: style.background = .palette(code - 100 + 8)
      case 38, 48:
        var color: Color?
        switch codes.popFirst() {
        case 5: color = codes.popFirst().map(Color.palette)
        case 2 where codes.count >= 3:
          color = .rgb(codes.popFirst()!, codes.popFirst()!, codes.popFirst()!)
        default: break
        }
        if code == 38 { style.foreground = color } else { style.background = color }
      default: break
      }
    }
  }

  static func nsColor(_ color: Color) -> NSColor {
    func rgb(_ r: Int, _ g: Int, _ b: Int) -> NSColor {
      NSColor(srgbRed: Double(r) / 255, green: Double(g) / 255, blue: Double(b) / 255, alpha: 1)
    }
    switch color {
    case .rgb(let r, let g, let b): return rgb(r, g, b)
    case .palette(let index):
      // The first sixteen follow the appearance, so that they read on both backgrounds.
      let system: [NSColor] = [
        .textColor, .systemRed, .systemGreen, .systemOrange, .systemBlue, .systemPurple, .systemTeal,
        .secondaryLabelColor,
      ]
      if (0..<16).contains(index) { return system[index % 8] }
      if index < 232 {
        let value = max(0, min(215, index - 16))
        func level(_ step: Int) -> Int { step == 0 ? 0 : 55 + step * 40 }
        return rgb(level(value / 36), level(value / 6 % 6), level(value % 6))
      }
      let gray = 8 + (min(index, 255) - 232) * 10
      return rgb(gray, gray, gray)
    }
  }
}
