/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import AppKit
import SwiftUI

/// The text view of the logs. It adds and removes only what changed, so that a long log stays
/// fast, follows the end while the user is there, and finds text.
@MainActor
final class LogTextController: NSObject {
  let scroll: NSScrollView
  let textView: CodeTextView
  /// The user scrolled to the top.
  var onTop: () -> Void = {}
  /// Whether the end of the log is far above.
  var onFarFromEnd: (Bool) -> Void = { _ in }

  private var lines: [String] = []
  /// The length of each shown line in the text, its line break included.
  private var lengths: [Int] = []
  private var formatKey = ""
  private var follows = true
  private var wasAtTop = false
  private var matches: [NSRange] = []
  private var active: NSRange?
  private var highlighted: [NSRange] = []

  override init() {
    (scroll, textView) = CodeTextView.scrollable(CodeTextView.self)
    super.init()
    textView.isEditable = false
    textView.setAccessibilityLabel("Logs")
    scroll.contentView.postsBoundsChangedNotifications = true
    NotificationCenter.default.addObserver(
      self, selector: #selector(scrolled), name: NSView.boundsDidChangeNotification, object: scroll.contentView)
  }

  private var font: NSFont { .monospacedSystemFont(ofSize: NSFont.smallSystemFontSize, weight: .regular) }

  private func text(_ line: String) -> NSAttributedString {
    let result = NSMutableAttributedString()
    for run in ANSIText.runs(line) {
      var attributes: [NSAttributedString.Key: Any] = [
        .font: run.style.bold ? NSFont.monospacedSystemFont(ofSize: font.pointSize, weight: .bold) : font,
        .foregroundColor: run.style.foreground.map(ANSIText.nsColor) ?? .textColor,
      ]
      if let background = run.style.background { attributes[.backgroundColor] = ANSIText.nsColor(background) }
      if run.style.underline { attributes[.underlineStyle] = NSUnderlineStyle.single.rawValue }
      result.append(NSAttributedString(string: run.text, attributes: attributes))
    }
    result.append(NSAttributedString(string: "\n", attributes: [.font: font]))
    return result
  }

  var shownText: String { textView.string }

  /// Shows `next`, each line as `format` writes it. `key` names the format.
  func show(_ next: [String], key: String, format: (String) -> String) {
    guard let storage = textView.textStorage else { return }
    if key != formatKey {
      formatKey = key
      lines = []
      lengths = []
      storage.setAttributedString(NSAttributedString())
    } else if next == lines {
      return
    }
    if insert(next, into: storage, format: format) { return }
    // The oldest lines can be gone, and what followed them changed only near the end.
    let dropped = next.first.flatMap { lines.firstIndex(of: $0) } ?? lines.count
    var kept = 0
    while dropped + kept < lines.count, kept < next.count, lines[dropped + kept] == next[kept] { kept += 1 }
    let anchor = kept == 0 && !follows ? lines.first : nil

    let head = lengths.prefix(dropped).reduce(0, +)
    let keptLength = lengths.dropFirst(dropped).prefix(kept).reduce(0, +)
    storage.beginEditing()
    let tail = NSRange(location: head + keptLength, length: storage.length - head - keptLength)
    let added = NSMutableAttributedString()
    var newLengths = Array(lengths.dropFirst(dropped).prefix(kept))
    for line in next.dropFirst(kept) {
      let piece = text(format(line))
      newLengths.append(piece.length)
      added.append(piece)
    }
    storage.replaceCharacters(in: tail, with: added)
    storage.deleteCharacters(in: NSRange(location: 0, length: head))
    storage.endEditing()
    shows(next, newLengths)

    if follows {
      scrollToEnd()
    } else if let anchor, let index = next.firstIndex(of: anchor) {
      // Older lines came in front: the line that was first stays in sight.
      textView.scrollRangeToVisible(NSRange(location: lengths.prefix(index).reduce(0, +), length: 0))
    }
  }

  /// The case where every shown line stays, as when older lines load, in front of them or between
  /// those of other pods: only the new lines are written. False when a shown line is gone.
  private func insert(_ next: [String], into storage: NSTextStorage, format: (String) -> String) -> Bool {
    guard !lines.isEmpty, next.count >= lines.count else { return false }
    var isNew = [Bool](repeating: true, count: next.count)
    var old = 0
    for (index, line) in next.enumerated() where old < lines.count && line == lines[old] {
      isNew[index] = false
      old += 1
    }
    guard old == lines.count else { return false }

    let first = lines[0]
    var newLengths: [Int] = []
    newLengths.reserveCapacity(next.count)
    var location = 0
    var index = 0
    old = 0
    storage.beginEditing()
    while index < next.count {
      if isNew[index] {
        let added = NSMutableAttributedString()
        while index < next.count, isNew[index] {
          let piece = text(format(next[index]))
          newLengths.append(piece.length)
          added.append(piece)
          index += 1
        }
        storage.insert(added, at: location)
        location += added.length
      } else {
        newLengths.append(lengths[old])
        location += lengths[old]
        old += 1
        index += 1
      }
    }
    storage.endEditing()
    let cameInFront = isNew[0]
    shows(next, newLengths)

    if follows {
      scrollToEnd()
    } else if cameInFront, let index = next.indices.first(where: { !isNew[$0] && next[$0] == first }) {
      textView.scrollRangeToVisible(NSRange(location: newLengths.prefix(index).reduce(0, +), length: 0))
    }
    return true
  }

  private func shows(_ next: [String], _ newLengths: [Int]) {
    lines = next
    lengths = newLengths
    matches = []
    active = nil
    highlighted = []
  }

  func scrollToEnd() {
    follows = true
    textView.layoutManager?.ensureLayout(
      forCharacterRange: NSRange(location: max(0, (textView.string as NSString).length - 1), length: 0))
    textView.scrollRangeToVisible(NSRange(location: (textView.string as NSString).length, length: 0))
    onFarFromEnd(false)
  }

  @objc private func scrolled() {
    let visible = scroll.contentView.bounds
    let height = textView.frame.height
    follows = visible.maxY >= height - 4
    onFarFromEnd(height - visible.maxY > visible.height)
    let atTop = visible.minY <= 0 && height > visible.height
    if atTop && !wasAtTop { onTop() }
    wasAtTop = atTop
    highlight()
  }

  // MARK: Search

  /// The places of `query` in the text, without regard to case.
  nonisolated static func matches(of query: String, in text: String) -> [NSRange] {
    guard !query.isEmpty else { return [] }
    let text = text as NSString
    var result: [NSRange] = []
    var from = 0
    while from < text.length {
      let found = text.range(
        of: query, options: .caseInsensitive, range: NSRange(location: from, length: text.length - from))
      if found.location == NSNotFound { break }
      result.append(found)
      from = NSMaxRange(found)
    }
    return result
  }

  /// Finds `query` and returns how often it is there.
  func find(_ query: String) -> Int {
    matches = Self.matches(of: query, in: textView.string)
    active = nil
    highlight()
    return matches.count
  }

  /// Marks a match as the current one and shows it.
  func reveal(_ index: Int) {
    guard matches.indices.contains(index) else { return }
    active = matches[index]
    follows = false
    textView.scrollRangeToVisible(matches[index])
    highlight()
  }

  /// Colours the matches that are in sight only, as there can be very many.
  private func highlight() {
    guard let layout = textView.layoutManager, let container = textView.textContainer else { return }
    let length = (textView.string as NSString).length
    for range in highlighted where NSMaxRange(range) <= length {
      layout.removeTemporaryAttribute(.backgroundColor, forCharacterRange: range)
    }
    highlighted = []
    guard !matches.isEmpty else { return }
    let glyphs = layout.glyphRange(forBoundingRect: textView.visibleRect, in: container)
    let visible = layout.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
    var (low, high) = (0, matches.count)
    while low < high {
      let middle = (low + high) / 2
      if NSMaxRange(matches[middle]) <= visible.location { low = middle + 1 } else { high = middle }
    }
    for range in matches[low...].prefix(while: { $0.location < NSMaxRange(visible) }) {
      mark(range, .systemYellow.withAlphaComponent(0.4), layout)
    }
    if let active { mark(active, .systemOrange.withAlphaComponent(0.7), layout) }
  }

  private func mark(_ range: NSRange, _ color: NSColor, _ layout: NSLayoutManager) {
    layout.addTemporaryAttribute(.backgroundColor, value: color, forCharacterRange: range)
    highlighted.append(range)
  }
}

/// The logs of a tab in the text view of its controller.
struct LogText: NSViewRepresentable {
  let controller: LogTextController
  let lines: [String]
  let formatKey: String
  let format: (String) -> String
  let wraps: Bool
  /// Runs after the text changed, to search it again.
  let changed: () -> Void

  func makeNSView(context: Context) -> NSView {
    let container = NSView()
    controller.scroll.frame = container.bounds
    controller.scroll.autoresizingMask = [.width, .height]
    container.addSubview(controller.scroll)
    return container
  }

  func updateNSView(_ view: NSView, context: Context) {
    controller.textView.setWraps(wraps)
    let before = controller.shownText.utf16.count
    let first = controller.shownText.prefix(64)
    controller.show(lines, key: formatKey, format: format)
    if before != controller.shownText.utf16.count || first != controller.shownText.prefix(64) {
      Task { @MainActor in changed() }
    }
  }
}
