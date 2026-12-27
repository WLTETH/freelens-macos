/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import AppKit

/// A text view for code and logs: plain monospaced text without the substitutions of prose, and
/// the keys of the find bar.
class CodeTextView: NSTextView {
  /// The keys of find, which a view with a search of its own takes over. `false` leaves the key.
  var onFind: ((NSTextFinder.Action) -> Bool)?
  /// The number of spaces of the Tab key.
  var tabSize = 2

  /// A scroll view with a text view on TextKit 1, which lays out long texts only as they show.
  static func scrollable<View: CodeTextView>(_ type: View.Type) -> (NSScrollView, View) {
    let storage = NSTextStorage()
    let layout = NSLayoutManager()
    layout.allowsNonContiguousLayout = true
    storage.addLayoutManager(layout)
    let container = NSTextContainer(size: NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude))
    layout.addTextContainer(container)
    let view = View(frame: NSRect(x: 0, y: 0, width: 400, height: 200), textContainer: container)
    view.minSize = .zero
    view.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
    view.isVerticallyResizable = true
    view.autoresizingMask = [.width]
    view.textContainerInset = NSSize(width: 4, height: 4)
    view.isRichText = false
    view.usesFontPanel = false
    view.isAutomaticQuoteSubstitutionEnabled = false
    view.isAutomaticDashSubstitutionEnabled = false
    view.isAutomaticTextReplacementEnabled = false
    view.isAutomaticSpellingCorrectionEnabled = false
    view.isAutomaticLinkDetectionEnabled = false
    view.isAutomaticTextCompletionEnabled = false
    view.isContinuousSpellCheckingEnabled = false
    view.isGrammarCheckingEnabled = false
    view.smartInsertDeleteEnabled = false
    view.drawsBackground = true
    view.backgroundColor = .textBackgroundColor
    view.textColor = .textColor
    view.insertionPointColor = .textColor
    let scroll = NSScrollView()
    scroll.hasVerticalScroller = true
    scroll.hasHorizontalScroller = true
    scroll.autohidesScrollers = true
    scroll.documentView = view
    return (scroll, view)
  }

  required override init(frame: NSRect, textContainer: NSTextContainer?) {
    super.init(frame: frame, textContainer: textContainer)
  }

  required init?(coder: NSCoder) { super.init(coder: coder) }

  /// Long lines go on in the next line, or past the edge with a horizontal scroller.
  func setWraps(_ wraps: Bool) {
    guard let textContainer, let scroll = enclosingScrollView else { return }
    isHorizontallyResizable = !wraps
    textContainer.widthTracksTextView = wraps
    if wraps {
      setFrameSize(NSSize(width: scroll.contentSize.width, height: frame.height))
      textContainer.size = NSSize(width: scroll.contentSize.width, height: .greatestFiniteMagnitude)
    } else {
      textContainer.size = NSSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
    }
  }

  override func performKeyEquivalent(with event: NSEvent) -> Bool {
    let flags = event.modifierFlags.intersection([.command, .shift, .option, .control])
    guard window?.firstResponder === self, flags == .command || flags == [.command, .shift] else {
      return super.performKeyEquivalent(with: event)
    }
    let action: NSTextFinder.Action
    switch (event.charactersIgnoringModifiers?.lowercased(), flags.contains(.shift)) {
    case ("f", false): action = .showFindInterface
    case ("g", false): action = .nextMatch
    case ("g", true): action = .previousMatch
    default: return super.performKeyEquivalent(with: event)
    }
    if onFind?(action) == true { return true }
    let item = NSMenuItem()
    item.tag = action.rawValue
    performTextFinderAction(item)
    return true
  }

  override func insertTab(_ sender: Any?) {
    insertText(String(repeating: " ", count: max(1, tabSize)), replacementRange: selectedRange())
  }

  /// A new line starts with the spaces of the line before it.
  override func insertNewline(_ sender: Any?) {
    let text = string as NSString
    let start = text.lineRange(for: NSRange(location: selectedRange().location, length: 0)).location
    var end = start
    while end < selectedRange().location, text.character(at: end) == 32 { end += 1 }
    insertText("\n" + String(repeating: " ", count: end - start), replacementRange: selectedRange())
  }
}
