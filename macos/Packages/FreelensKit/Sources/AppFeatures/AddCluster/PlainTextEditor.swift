/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import AppKit
import SwiftUI

/// A text view for YAML: a monospaced font, and none of the substitutions that would change the
/// text, such as smart quotes, smart dashes or spelling correction.
struct PlainTextEditor: NSViewRepresentable {
  @Binding var text: String
  var isEditable = true
  var focusesOnAppear = false
  var accessibilityLabel: String

  func makeCoordinator() -> Coordinator {
    Coordinator(text: $text)
  }

  func makeNSView(context: Context) -> NSScrollView {
    let scrollView = NSTextView.scrollableTextView()
    scrollView.borderType = .noBorder
    scrollView.drawsBackground = false
    guard let textView = scrollView.documentView as? NSTextView else { return scrollView }
    textView.delegate = context.coordinator
    textView.font = .monospacedSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
    textView.isRichText = false
    textView.allowsUndo = true
    textView.isAutomaticQuoteSubstitutionEnabled = false
    textView.isAutomaticDashSubstitutionEnabled = false
    textView.isAutomaticTextReplacementEnabled = false
    textView.isAutomaticSpellingCorrectionEnabled = false
    textView.isContinuousSpellCheckingEnabled = false
    textView.isGrammarCheckingEnabled = false
    textView.isAutomaticLinkDetectionEnabled = false
    textView.smartInsertDeleteEnabled = false
    textView.textContainerInset = NSSize(width: 4, height: 6)
    textView.drawsBackground = false
    textView.isEditable = isEditable
    textView.isSelectable = true
    textView.string = text
    textView.setAccessibilityLabel(accessibilityLabel)
    if focusesOnAppear {
      DispatchQueue.main.async { textView.window?.makeFirstResponder(textView) }
    }
    return scrollView
  }

  func updateNSView(_ scrollView: NSScrollView, context: Context) {
    guard let textView = scrollView.documentView as? NSTextView else { return }
    context.coordinator.text = $text
    if textView.string != text {
      textView.string = text
    }
    textView.isEditable = isEditable
  }

  final class Coordinator: NSObject, NSTextViewDelegate {
    var text: Binding<String>

    init(text: Binding<String>) {
      self.text = text
    }

    func textDidChange(_ notification: Notification) {
      guard let textView = notification.object as? NSTextView else { return }
      text.wrappedValue = textView.string
    }
  }
}

/// The frame of a page with settings, as `SettingLayout`: a Close button in the toolbar, and
/// Escape, go back to the page before, or to the catalog when there is none.
struct SettingPageFrame<Content: View>: View {
  let navigator: Navigator
  @ViewBuilder let content: Content

  var body: some View {
    ScrollView {
      content
        .frame(maxWidth: 720, alignment: .leading)
        .padding(.horizontal, 32)
        .padding(.vertical, 24)
        .frame(maxWidth: .infinity)
    }
    .toolbar {
      ToolbarItem(placement: .primaryAction) {
        Button(action: close) {
          Label("Close", systemImage: "xmark")
        }
        .help("Close")
        .keyboardShortcut(.cancelAction)
      }
    }
  }

  private func close() {
    if navigator.canGoBack {
      navigator.goBack()
    } else {
      navigator.navigate(to: .catalog())
    }
  }
}
