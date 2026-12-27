/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import DesignSystem
import SwiftUI

/// A text field that keeps what is typed and saves it when the field loses focus or Return is
/// pressed, as the `Input` of the Electron settings does. It follows a value saved elsewhere.
struct CommitTextField: View {
  let title: String
  let saved: String
  var prompt: String?
  var isSecure = false
  var maxLength: Int?
  var accessibilityIdentifier: String?
  let commit: (String) -> Void

  @State private var draft: String
  @FocusState private var isFocused: Bool

  init(
    _ title: String, saved: String, prompt: String? = nil, isSecure: Bool = false, maxLength: Int? = nil,
    accessibilityIdentifier: String? = nil, commit: @escaping (String) -> Void
  ) {
    self.title = title
    self.saved = saved
    self.prompt = prompt
    self.isSecure = isSecure
    self.maxLength = maxLength
    self.accessibilityIdentifier = accessibilityIdentifier
    self.commit = commit
    _draft = State(initialValue: saved)
  }

  var body: some View {
    field
      .labelsHidden()
      .focused($isFocused)
      .onSubmit { commit(draft) }
      .onChange(of: isFocused) { _, focused in
        if !focused { commit(draft) }
      }
      .onChange(of: saved) { _, value in draft = value }
      .onChange(of: draft) { _, value in
        if let maxLength, value.count > maxLength { draft = String(value.prefix(maxLength)) }
      }
      .accessibilityIdentifier(accessibilityIdentifier ?? title)
  }

  @ViewBuilder
  private var field: some View {
    if isSecure {
      SecureField(title, text: $draft, prompt: prompt.map { Text($0) })
    } else {
      TextField(title, text: $draft, prompt: prompt.map { Text($0) })
    }
  }
}

/// The explanation under a field.
struct SettingHint: View {
  let text: String

  init(_ text: String) {
    self.text = text
  }

  var body: some View {
    Text(text)
      .font(.caption)
      .foregroundStyle(.secondary)
      .fixedSize(horizontal: false, vertical: true)
  }
}

/// A setting: its title, the control and an optional explanation under it.
struct SettingSection<Content: View>: View {
  let title: String
  var hint: String?
  @ViewBuilder var content: Content

  var body: some View {
    Section {
      content
      if let hint { SettingHint(hint) }
    } header: {
      Text(title)
    }
  }
}

extension View {
  /// The form of a settings page: grouped, on the plain window background.
  func settingsForm() -> some View {
    formStyle(.grouped).scrollContentBackground(.hidden)
  }
}

/// A text of the form that shows an error in red under a field.
struct SettingError: View {
  let text: String

  var body: some View {
    Label(text, systemImage: "exclamationmark.triangle.fill")
      .font(.caption)
      .foregroundStyle(StatusTone.error.text)
      .fixedSize(horizontal: false, vertical: true)
  }
}

private struct CommitOnBlur: ViewModifier {
  let action: () -> Void
  @FocusState private var isFocused: Bool

  func body(content: Content) -> some View {
    content
      .focused($isFocused)
      .onSubmit(action)
      .onChange(of: isFocused) { _, focused in
        if !focused { action() }
      }
  }
}

extension View {
  /// Runs `action` when Return is pressed and when the field loses focus.
  func commitOnBlur(_ action: @escaping () -> Void) -> some View {
    modifier(CommitOnBlur(action: action))
  }
}
