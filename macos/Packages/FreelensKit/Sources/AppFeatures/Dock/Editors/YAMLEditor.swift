/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import AppKit
import SwiftUI

/// The AppKit view of an editor, which a tab keeps while other tabs show, so that the undo and the
/// place of the text stay.
@MainActor
final class YAMLEditorSurface: NSObject, NSTextViewDelegate, @preconcurrency NSTextStorageDelegate {
  let scroll: NSScrollView
  let textView: CodeTextView
  private let ruler: LineNumberRuler
  /// The editor with its minimap, which a view shows.
  let view: EditorContainerView
  var onChange: (String) -> Void = { _ in }
  private var font = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
  private var errorRange: NSRange?
  private var isReplacing = false
  /// Its own, so that the undo of one editor never changes the text of another.
  private let undo = UndoManager()

  override init() {
    (scroll, textView) = CodeTextView.scrollable(CodeTextView.self)
    ruler = LineNumberRuler(scrollView: scroll, textView: textView)
    view = EditorContainerView(scroll: scroll, textView: textView)
    super.init()
    textView.allowsUndo = true
    textView.usesFindBar = true
    textView.isIncrementalSearchingEnabled = true
    textView.delegate = self
    textView.textStorage?.delegate = self
    textView.setAccessibilityLabel("YAML editor")
    scroll.verticalRulerView = ruler
    scroll.hasVerticalRuler = true
    textView.setWraps(false)
  }

  func apply(_ settings: EditorConfiguration) {
    let size = settings.fontSize > 0 ? settings.fontSize : 12
    let font =
      NSFont(name: settings.fontFamily, size: size) ?? .monospacedSystemFont(ofSize: size, weight: .regular)
    view.showMinimap(settings.minimapEnabled)
    view.minimapSide = settings.minimapSide ?? "right"
    textView.tabSize = Int(settings.tabSize)
    ruler.mode = settings.lineNumbers
    scroll.rulersVisible = settings.lineNumbers != "off"
    guard font != self.font || textView.font != font else { return }
    self.font = font
    textView.font = font
    textView.typingAttributes = [.font: font, .foregroundColor: NSColor.textColor]
    if let storage = textView.textStorage {
      YAMLHighlighter.highlight(storage, in: NSRange(location: 0, length: storage.length))
    }
    ruler.reload()
    view.minimap.textChanged()
  }

  /// Shows a text from outside the editor, such as a template or the loaded values. It can be
  /// undone when it replaces a text that the editor had.
  func show(_ text: String) {
    guard textView.string != text else { return }
    let whole = NSRange(location: 0, length: (textView.string as NSString).length)
    isReplacing = true
    defer { isReplacing = false }
    if whole.length == 0 {
      textView.string = text
      textView.font = font
      undo.removeAllActions()
    } else if textView.shouldChangeText(in: whole, replacementString: text) {
      textView.textStorage?.replaceCharacters(in: whole, with: text)
      textView.didChangeText()
    } else {
      textView.string = text
    }
    textView.setSelectedRange(NSRange(location: 0, length: 0))
  }

  /// Marks the line of a YAML error; `line` starts at 1.
  func mark(line: Int?) {
    guard let layout = textView.layoutManager else { return }
    let text = textView.string as NSString
    if let errorRange, NSMaxRange(errorRange) <= text.length {
      layout.removeTemporaryAttribute(.backgroundColor, forCharacterRange: errorRange)
    }
    errorRange = nil
    guard let line, text.length > 0 else { return }
    var location = 0
    for _ in 1..<max(1, line) {
      let next = NSMaxRange(text.lineRange(for: NSRange(location: location, length: 0)))
      if next >= text.length { break }
      location = next
    }
    let range = text.lineRange(for: NSRange(location: location, length: 0))
    layout.addTemporaryAttribute(
      .backgroundColor, value: NSColor.systemRed.withAlphaComponent(0.18), forCharacterRange: range)
    errorRange = range
  }

  func undoManager(for view: NSTextView) -> UndoManager? { undo }

  func textDidChange(_ notification: Notification) {
    // Also an undo or a redo of a text from outside is a change of the user.
    if !isReplacing { onChange(textView.string) }
  }

  func textViewDidChangeSelection(_ notification: Notification) {
    ruler.needsDisplay = true
  }

  func textStorage(
    _ textStorage: NSTextStorage, didProcessEditing editedMask: NSTextStorageEditActions, range editedRange: NSRange,
    changeInLength delta: Int
  ) {
    guard editedMask.contains(.editedCharacters) else { return }
    errorRange = nil
    YAMLHighlighter.highlight(textStorage, in: editedRange)
    ruler.reload()
    view.minimap.textChanged()
  }
}

/// The YAML editor of the dock: highlighting, line numbers, find and undo, with the font settings
/// of the preferences.
struct YAMLEditor: NSViewRepresentable {
  var text: String
  var settings: EditorConfiguration
  var errorLine: Int?
  /// `nil` makes a view of its own, which lasts as long as this one.
  var surface: YAMLEditorSurface?
  /// Takes the keyboard when it appears.
  var focuses = true
  var onChange: (String) -> Void

  func makeCoordinator() -> YAMLEditorSurface { surface ?? YAMLEditorSurface() }

  func makeNSView(context: Context) -> NSView {
    let container = NSView()
    let editor = context.coordinator.view
    editor.frame = container.bounds
    editor.autoresizingMask = [.width, .height]
    container.addSubview(editor)
    if focuses {
      let textView = context.coordinator.textView
      Task { @MainActor in textView.window?.makeFirstResponder(textView) }
    }
    return container
  }

  func updateNSView(_ view: NSView, context: Context) {
    let surface = context.coordinator
    surface.onChange = onChange
    surface.apply(settings)
    surface.textView.isEditable = context.environment.isEnabled
    surface.show(text)
    surface.mark(line: errorLine)
  }
}
