/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import DesignSystem
import SidecarClient
import SwiftUI

/// The themes: a card per theme that selects it, with Export, and Remove for an imported one;
/// Import; and the files of the themes directory that main could not apply (`themes.tsx`).
struct ThemeGallerySection: View {
  let model: PreferencesModel
  @State private var importsTheme = false

  var body: some View {
    let selected = model.themes.theme(named: model.preferences.theme).name
    Section {
      LazyVGrid(columns: [GridItem(.adaptive(minimum: 190), spacing: 12, alignment: .top)], spacing: 12) {
        ForEach(model.themes.themes) { theme in
          ThemeCard(theme: theme, isSelected: theme.name == selected, model: model)
        }
      }
      .padding(.vertical, 4)
      HStack {
        Button("Import theme…") { importsTheme = true }
        Spacer()
      }
      if !model.themes.invalidFiles.isEmpty {
        VStack(alignment: .leading, spacing: 8) {
          Text("Files not applied").font(.headline)
          ForEach(model.themes.invalidFiles) { file in
            VStack(alignment: .leading, spacing: 2) {
              Text(file.fileName).bold()
              Text(file.error)
                .font(.callout.monospaced())
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
            }
          }
        }
      }
    } header: {
      Text("Theme")
    }
    .sheet(isPresented: $importsTheme) {
      ImportThemeSheet(model: model)
    }
  }
}

private struct ThemeCard: View {
  let theme: AvailableTheme
  let isSelected: Bool
  let model: PreferencesModel

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      Button {
        model.change(.theme(theme.name))
      } label: {
        VStack(alignment: .leading, spacing: 6) {
          HStack(spacing: 6) {
            ForEach(theme.variants, id: \.variant) { variant in
              ThemePreview(colors: variant.colors)
            }
          }
          HStack(spacing: 6) {
            Text(theme.displayName).font(.headline)
            if !theme.isBuiltIn {
              Text("Imported")
                .font(.caption)
                .foregroundStyle(.secondary)
            }
          }
          if !theme.details.isEmpty {
            Text(theme.details)
              .font(.callout)
              .foregroundStyle(.secondary)
              .lineLimit(3)
              .fixedSize(horizontal: false, vertical: true)
          }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(.rect)
      }
      .buttonStyle(.plain)
      .accessibilityLabel(theme.displayName)
      .accessibilityHint(theme.details)
      .accessibilityAddTraits(isSelected ? .isSelected : [])

      HStack(spacing: 12) {
        Button("Export") { Task { await model.exportTheme(theme.name) } }
          .accessibilityLabel("Export \(theme.displayName)")
        if !theme.isBuiltIn {
          Button("Remove") { model.removeTheme(theme) }
            .accessibilityLabel("Remove \(theme.displayName)")
        }
      }
      .buttonStyle(.link)
      .font(.callout)
    }
    .padding(10)
    .background(.background.secondary, in: .rect(cornerRadius: 10))
    .overlay {
      // The selected theme has the accent ring; the others a faint edge.
      RoundedRectangle(cornerRadius: 10)
        .strokeBorder(isSelected ? Color.accentColor : Color.secondary.opacity(0.3), lineWidth: isSelected ? 2 : 1)
    }
  }
}

/// A small picture of a variant: its sidebar, content and primary button.
private struct ThemePreview: View {
  let colors: ThemePreviewColors

  var body: some View {
    HStack(spacing: 0) {
      VStack(alignment: .leading, spacing: 4) {
        line(colors.primary)
        line(colors.textColorPrimary)
        line(colors.textColorPrimary)
      }
      .padding(5)
      .frame(width: 26, height: 48, alignment: .topLeading)
      .background(HexColor.color(colors.sidebarBackground))
      VStack(alignment: .leading, spacing: 4) {
        line(colors.textColorAccent)
        line(colors.textColorSecondary)
        RoundedRectangle(cornerRadius: 2)
          .fill(HexColor.color(colors.buttonPrimaryBackground))
          .frame(width: 18, height: 7)
      }
      .padding(5)
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
      .background(HexColor.color(colors.contentColor))
    }
    .frame(width: 80, height: 48)
    .background(HexColor.color(colors.mainBackground))
    .clipShape(.rect(cornerRadius: 6))
    .accessibilityHidden(true)
  }

  private func line(_ color: String) -> some View {
    Capsule().fill(HexColor.color(color)).frame(height: 3)
  }
}

/// The dialog that imports a theme from a URL, or from a file main asks for.
private struct ImportThemeSheet: View {
  let model: PreferencesModel
  @Environment(\.dismiss) private var dismiss
  @State private var url = ""
  @State private var error: String?
  @State private var busy = false
  /// Counts the attempts, so that the answer to one the dialog has moved past changes nothing.
  @State private var attempt = 0

  private var urlIsValid: Bool {
    guard let components = URLComponents(string: url), let scheme = components.scheme?.lowercased(),
      scheme == "https" || scheme == "http", components.host?.isEmpty == false
    else { return false }
    return true
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      Text("Import a theme").font(.headline)
      HStack {
        TextField("URL", text: $url, prompt: Text("URL of a theme file (.yaml, .yml, .json)"))
          .labelsHidden()
          .disabled(busy)
          .onChange(of: url) { error = nil }
        Button("Browse…") { run(["action": "choose"]) }
          .disabled(busy)
      }
      if !url.isEmpty, !urlIsValid {
        Text("Enter an https: or http: URL")
          .font(.callout)
          .foregroundStyle(StatusTone.error.text)
      }
      if let error {
        Text(error)
          .font(.callout)
          .foregroundStyle(StatusTone.error.text)
          .textSelection(.enabled)
          .fixedSize(horizontal: false, vertical: true)
          .accessibilityAddTraits(.isStaticText)
      }
      HStack {
        Spacer()
        Button("Cancel", role: .cancel) {
          attempt += 1
          dismiss()
        }
        .keyboardShortcut(.cancelAction)
        Button {
          run(["action": "url", "url": .string(url)])
        } label: {
          ZStack {
            Text("Import").opacity(busy ? 0 : 1)
            if busy { ProgressView().controlSize(.small) }
          }
        }
        .keyboardShortcut(.defaultAction)
        .buttonStyle(.borderedProminent)
        .disabled(busy || url.isEmpty || !urlIsValid)
        .accessibilityLabel("Import")
      }
    }
    .padding(20)
    .frame(minWidth: 440, idealWidth: 500)
  }

  private func run(_ request: JSONValue) {
    attempt += 1
    let current = attempt
    busy = true
    error = nil
    Task {
      let outcome = await model.runThemeImport(request)
      guard current == attempt else { return }
      busy = false
      switch outcome {
      case .close: dismiss()
      case .stay(let message): error = message
      }
    }
  }
}
