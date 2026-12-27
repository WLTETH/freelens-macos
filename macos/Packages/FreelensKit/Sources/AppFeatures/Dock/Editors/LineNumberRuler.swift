/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import AppKit

/// The line numbers of the editor, as `lineNumbers` of the preferences asks for them.
final class LineNumberRuler: NSRulerView {
  var mode = "on" { didSet { needsDisplay = true } }
  private var starts: [Int]?
  private weak var textView: NSTextView?

  init(scrollView: NSScrollView, textView: NSTextView) {
    self.textView = textView
    super.init(scrollView: scrollView, orientation: .verticalRuler)
    clientView = textView
    ruleThickness = 40
    clipsToBounds = true
  }

  required init(coder: NSCoder) { super.init(coder: coder) }

  /// The text changed.
  func reload() {
    starts = nil
    needsDisplay = true
  }

  private func lineStarts(_ text: NSString) -> [Int] {
    if let starts { return starts }
    var result = [0]
    var from = 0
    while from < text.length {
      let found = text.range(of: "\n", options: .literal, range: NSRange(location: from, length: text.length - from))
      if found.location == NSNotFound { break }
      from = found.location + 1
      result.append(from)
    }
    starts = result
    return result
  }

  private func line(at location: Int, _ starts: [Int]) -> Int {
    var (low, high) = (0, starts.count - 1)
    while low < high {
      let middle = (low + high + 1) / 2
      if starts[middle] <= location { low = middle } else { high = middle - 1 }
    }
    return low
  }

  override func drawHashMarksAndLabels(in rect: NSRect) {
    guard let textView, let layout = textView.layoutManager, let container = textView.textContainer else { return }
    let text = textView.string as NSString
    let starts = lineStarts(text)
    let current = line(at: textView.selectedRange().location, starts)
    let attributes: [NSAttributedString.Key: Any] = [
      .font: NSFont.monospacedDigitSystemFont(ofSize: NSFont.smallSystemFontSize, weight: .regular),
      .foregroundColor: NSColor.secondaryLabelColor,
    ]
    let visible = layout.glyphRange(forBoundingRect: textView.visibleRect, in: container)
    let characters = layout.characterRange(forGlyphRange: visible, actualGlyphRange: nil)
    var index = line(at: characters.location, starts)
    while index < starts.count, starts[index] <= NSMaxRange(characters) {
      let fragment: NSRect
      if starts[index] >= text.length {
        fragment = layout.extraLineFragmentRect
      } else {
        fragment = layout.lineFragmentRect(
          forGlyphAt: layout.glyphIndexForCharacter(at: starts[index]), effectiveRange: nil)
      }
      let number: Int? =
        switch mode {
        case "relative": index == current ? index + 1 : abs(index - current)
        case "interval": index == current || index == 0 || (index + 1) % 10 == 0 ? index + 1 : nil
        default: index + 1
        }
      if let number {
        let label = "\(number)" as NSString
        let size = label.size(withAttributes: attributes)
        let y = convert(NSPoint(x: 0, y: fragment.minY + textView.textContainerOrigin.y), from: textView).y
        label.draw(
          at: NSPoint(x: ruleThickness - size.width - 6, y: y + (fragment.height - size.height) / 2),
          withAttributes: attributes)
      }
      index += 1
    }
  }
}
