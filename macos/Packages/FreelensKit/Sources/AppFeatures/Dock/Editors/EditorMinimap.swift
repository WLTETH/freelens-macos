/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import AppKit

/// The scaled view of the document beside an editor. It marks the lines in sight, and a click or a
/// drag scrolls the editor. It draws only the lines that fit in it, so a long document costs no more
/// than a short one. The editor itself is what VoiceOver reads.
final class EditorMinimap: NSView {
  static let width: CGFloat = 80
  static let lineHeight: CGFloat = 2
  private static let columns = Int(width) - 8

  private let textView: NSTextView
  private let scroll: NSScrollView
  /// Where each line starts, found again after a change of the text.
  private var cachedStarts: [Int]?
  private var drag: (y: CGFloat, line: CGFloat)?

  init(textView: NSTextView, scroll: NSScrollView) {
    self.textView = textView
    self.scroll = scroll
    super.init(frame: .zero)
    setAccessibilityElement(false)
    setAccessibilityHidden(true)
    scroll.contentView.postsBoundsChangedNotifications = true
    scroll.contentView.postsFrameChangedNotifications = true
    for name in [NSView.boundsDidChangeNotification, NSView.frameDidChangeNotification] {
      NotificationCenter.default.addObserver(self, selector: #selector(moved), name: name, object: scroll.contentView)
    }
  }

  required init?(coder: NSCoder) { fatalError("Not used in a nib") }

  override var isFlipped: Bool { true }

  @objc private func moved() { needsDisplay = true }

  func textChanged() {
    cachedStarts = nil
    needsDisplay = true
  }

  private var starts: [Int] {
    if let cachedStarts { return cachedStarts }
    let text = textView.string as NSString
    var starts = [0]
    var location = 0
    while location < text.length {
      var end = 0
      var contentsEnd = 0
      text.getLineStart(nil, end: &end, contentsEnd: &contentsEnd, for: NSRange(location: location, length: 0))
      if end > contentsEnd { starts.append(end) }
      location = end
    }
    cachedStarts = starts
    return starts
  }

  var lineCount: Int { starts.count }

  private func line(atCharacter index: Int) -> Int {
    var (low, high) = (0, starts.count)
    while low + 1 < high {
      let middle = (low + high) / 2
      if starts[middle] <= index { low = middle } else { high = middle }
    }
    return low
  }

  private var editorLineHeight: CGFloat {
    let font = textView.font ?? .monospacedSystemFont(ofSize: 12, weight: .regular)
    return textView.layoutManager?.defaultLineHeight(for: font) ?? 15
  }

  /// The first line in sight and how many lines are in sight. Lines can wrap, so the first comes
  /// from the text and not from the height.
  var visibleLines: (first: Int, count: Int) {
    guard let layout = textView.layoutManager, let container = textView.textContainer else { return (0, 0) }
    let glyphs = layout.glyphRange(forBoundingRect: textView.visibleRect, in: container)
    let characters = layout.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
    let first = line(atCharacter: characters.location)
    let count = max(1, Int(scroll.contentView.bounds.height / editorLineHeight))
    return (first, min(count, lineCount))
  }

  /// How far the map itself is scrolled, when the document is taller than it.
  private var offset: CGFloat {
    let total = CGFloat(lineCount) * Self.lineHeight
    guard total > bounds.height else { return 0 }
    let visible = visibleLines
    let hidden = max(1, lineCount - visible.count)
    return (total - bounds.height) * min(1, CGFloat(visible.first) / CGFloat(hidden))
  }

  /// The part of the map that stands for what the editor shows.
  var slider: NSRect {
    let visible = visibleLines
    return NSRect(
      x: 0, y: CGFloat(visible.first) * Self.lineHeight - offset, width: bounds.width,
      height: CGFloat(visible.count) * Self.lineHeight)
  }

  override func draw(_ dirtyRect: NSRect) {
    guard let storage = textView.textStorage else { return }
    let contrast = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
    NSColor.textColor.withAlphaComponent(contrast ? 0.25 : 0.1).setFill()
    slider.fill(using: .sourceOver)
    let offset = offset
    let first = max(0, Int((dirtyRect.minY + offset) / Self.lineHeight))
    let last = min(lineCount, Int((dirtyRect.maxY + offset) / Self.lineHeight) + 1)
    let text = storage.string as NSString
    var index = first
    while index < last {
      let start = starts[index]
      let end = index + 1 < starts.count ? starts[index + 1] : text.length
      let range = NSRange(location: start, length: min(end - start, Self.columns))
      let y = CGFloat(index) * Self.lineHeight - offset
      storage.enumerateAttribute(.foregroundColor, in: range) { value, run, _ in
        ((value as? NSColor) ?? .textColor).withAlphaComponent(contrast ? 0.9 : 0.55).setFill()
        var from: Int?
        for place in run.location...NSMaxRange(run) {
          let isBlank = place == NSMaxRange(run) || [32, 9, 10, 13].contains(text.character(at: place))
          if !isBlank, from == nil { from = place }
          if isBlank, let begin = from {
            NSRect(x: CGFloat(4 + begin - start), y: y, width: CGFloat(place - begin), height: Self.lineHeight - 0.5)
              .fill(using: .sourceOver)
            from = nil
          }
        }
      }
      index += 1
    }
  }

  /// Scrolls the editor so that a line, which can be a part of one, is at its top.
  private func scroll(toTop line: CGFloat) {
    guard let layout = textView.layoutManager else { return }
    let visible = visibleLines
    let wanted = max(0, min(line, CGFloat(lineCount - visible.count)))
    let index = min(Int(wanted), lineCount - 1)
    var y: CGFloat = 0
    let character = starts[index]
    if character < (textView.string as NSString).length {
      layout.ensureLayout(forCharacterRange: NSRange(location: character, length: 1))
      let glyph = layout.glyphIndexForCharacter(at: character)
      y = layout.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil).minY
    }
    y += (wanted - CGFloat(index)) * editorLineHeight + textView.textContainerOrigin.y
    let end = max(0, textView.frame.height - scroll.contentView.bounds.height)
    scroll.contentView.scroll(to: NSPoint(x: scroll.contentView.bounds.minX, y: index == 0 ? 0 : min(y, end)))
    scroll.reflectScrolledClipView(scroll.contentView)
    needsDisplay = true
  }

  /// A press: outside the slider it shows the place under the pointer first.
  func press(at y: CGFloat) {
    // The editor lays out only what it shows and estimates the rest. A jump needs the real places,
    // which are kept until the text changes.
    if let layout = textView.layoutManager, let container = textView.textContainer {
      layout.ensureLayout(for: container)
      textView.sizeToFit()
    }
    if !(slider.minY...slider.maxY).contains(y) {
      scroll(toTop: (y + offset) / Self.lineHeight - CGFloat(visibleLines.count) / 2)
    }
    drag = (y, CGFloat(visibleLines.first))
  }

  func drag(to y: CGFloat) {
    guard let drag else { return }
    let visible = visibleLines.count
    let travel = min(bounds.height, CGFloat(lineCount) * Self.lineHeight) - CGFloat(visible) * Self.lineHeight
    guard travel > 0 else { return }
    scroll(toTop: drag.line + (y - drag.y) / travel * CGFloat(lineCount - visible))
  }

  override func mouseDown(with event: NSEvent) { press(at: convert(event.locationInWindow, from: nil).y) }
  override func mouseDragged(with event: NSEvent) { drag(to: convert(event.locationInWindow, from: nil).y) }
  override func mouseUp(with event: NSEvent) { drag = nil }
  override func scrollWheel(with event: NSEvent) { scroll.scrollWheel(with: event) }
}

/// An editor and its minimap, on the side the preferences choose.
final class EditorContainerView: NSView {
  private let scroll: NSScrollView
  let minimap: EditorMinimap
  var minimapSide = "right" {
    didSet { if minimapSide != oldValue { needsLayout = true } }
  }

  init(scroll: NSScrollView, textView: NSTextView) {
    self.scroll = scroll
    minimap = EditorMinimap(textView: textView, scroll: scroll)
    super.init(frame: .zero)
    addSubview(scroll)
    addSubview(minimap)
  }

  required init?(coder: NSCoder) { fatalError("Not used in a nib") }

  func showMinimap(_ shows: Bool) {
    guard minimap.isHidden == shows else { return }
    minimap.isHidden = !shows
    needsLayout = true
  }

  override func layout() {
    super.layout()
    let width = minimap.isHidden ? 0 : min(EditorMinimap.width, bounds.width)
    let isLeft = minimapSide == "left"
    minimap.frame = NSRect(x: isLeft ? 0 : bounds.width - width, y: 0, width: width, height: bounds.height)
    scroll.frame = NSRect(x: isLeft ? width : 0, y: 0, width: bounds.width - width, height: bounds.height)
    minimap.needsDisplay = true
  }

  override func resizeSubviews(withOldSize oldSize: NSSize) {
    needsLayout = true
  }
}
