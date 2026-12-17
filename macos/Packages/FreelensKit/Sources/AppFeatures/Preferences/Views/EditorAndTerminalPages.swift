/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import DesignSystem
import Foundation
import SwiftUI

/// The Editor tab (`preference-items/editor`).
struct EditorPreferencesPage: View {
  let model: PreferencesModel

  private var editor: EditorConfiguration { model.preferences.editorConfiguration }

  private func update(_ change: (inout EditorConfiguration) -> Void) {
    var configuration = editor
    change(&configuration)
    model.change(.editorConfiguration(configuration))
  }

  var body: some View {
    PreferencePage {
      PreferenceSection(title: "Minimap") {
        Toggle(
          "Show minimap",
          isOn: Binding(get: { editor.minimapEnabled }, set: { value in update { $0.minimapEnabled = value } }))
        Picker(
          "Position",
          selection: Binding(get: { editor.minimapSide ?? "" }, set: { value in update { $0.minimapSide = value } })
        ) {
          ForEach(EditorConfiguration.minimapSides, id: \.self) { side in
            Text(side.capitalized).tag(side)
          }
        }
      }
      PreferenceSection(title: "Line numbers") {
        Picker(
          "Line numbers",
          selection: Binding(get: { editor.lineNumbers }, set: { value in update { $0.lineNumbers = value } })
        ) {
          ForEach(EditorConfiguration.lineNumberOptions, id: \.self) { option in
            Text(option.capitalized).tag(option)
          }
        }
        .labelsHidden()
      }
      PreferenceSection(title: "Tab size") {
        NumberField(
          label: "Tab size", value: editor.tabSize, range: 1...Double(Int32.max)
        ) { value in update { $0.tabSize = value } }
      }
      PreferenceSection(title: "Font size") {
        NumberField(
          label: "Font size", value: editor.fontSize, range: 10...Double(Int32.max)
        ) { value in update { $0.fontSize = value } }
      }
      PreferenceSection(title: "Font family") {
        TextField(
          "Font family",
          text: Binding(get: { editor.fontFamily }, set: { value in update { $0.fontFamily = value } })
        )
        .labelsHidden()
      }
    }
  }
}

/// The Terminal tab (`preference-items/terminal`).
struct TerminalPreferencesPage: View {
  let model: PreferencesModel
  @State private var lookup: TerminalShellLookup?
  /// The shell main starts when the setting is empty, the placeholder of the field.
  @State private var defaultShell = ProcessInfo.processInfo.environment["SHELL"] ?? ""
  @State private var latestLookup = 0
  @FocusState private var shellIsFocused: Bool

  private var terminal: TerminalConfiguration { model.preferences.terminalConfig }

  private func update(_ change: (inout TerminalConfiguration) -> Void) {
    var configuration = terminal
    change(&configuration)
    model.change(.terminalConfig(configuration))
  }

  var body: some View {
    PreferencePage {
      PreferenceSection(title: "Terminal Shell Path") {
        TextField(
          "Terminal Shell Path",
          text: Binding(get: { model.preferences.shell ?? "" }, set: { model.change(.shell($0)) }),
          prompt: Text(defaultShell)
        )
        .labelsHidden()
        .focused($shellIsFocused)
        .onSubmit { Task { await lookUpShell() } }
        .onChange(of: shellIsFocused) { _, focused in
          if !focused { Task { await lookUpShell() } }
        }
        if let lookup {
          Text(
            lookup.path.map { "Terminals start \($0)." }
              ?? "\"\(lookup.shell)\" was not found, so terminals cannot start it. Give the full path of a shell, or the name of one on the PATH."
          )
          .font(.callout)
          .foregroundStyle(lookup.path == nil ? StatusTone.error.text : StatusTone.success.text)
          .fixedSize(horizontal: false, vertical: true)
        }
      }
      PreferenceSection(title: "Terminal copy & paste") {
        Toggle(
          "Copy on select and paste on right-click",
          isOn: model.binding(\.terminalCopyOnSelect, PreferenceChange.terminalCopyOnSelect))
      }
      PreferenceSection(title: "Terminal theme") {
        Picker(
          "Terminal theme",
          selection: Binding(
            get: {
              model.themes.selectedTerminalTheme(
                name: model.preferences.terminalTheme, variant: model.preferences.terminalThemeVariant)
            },
            set: { value in
              let parts = value.split(separator: ":", maxSplits: 1).map(String.init)
              let variant: TerminalThemeVariant = parts.count > 1 && parts[1] == "light" ? .light : .dark
              model.change(.terminalTheme(parts.first ?? "", variant))
            })
        ) {
          Text("Match Freelens Theme").tag("")
          ForEach(model.themes.terminalThemeOptions, id: \.value) { option in
            Text(option.label).tag(option.value)
          }
        }
        .labelsHidden()
      }
      PreferenceSection(title: "Font size") {
        NumberField(label: "Font size", value: terminal.fontSize, range: 10...50) { value in
          update { $0.fontSize = value }
        }
      }
      PreferenceSection(title: "Font family") {
        Picker(
          "Font family",
          selection: Binding(
            get: { TerminalFontChoice.selected(terminal.fontFamily) },
            set: { value in update { $0.fontFamily = value } })
        ) {
          ForEach(TerminalFontChoice.options(for: terminal.fontFamily), id: \.self) { name in
            Text(name).tag(name)
          }
        }
        .labelsHidden()
      }
    }
    .task {
      // A broken setting shows its warning as soon as the tab opens. The lookup of an empty
      // setting also gives the shell main starts for it; for another setting it is asked apart.
      await lookUpShell()
      if let shell = model.preferences.shell, !shell.isEmpty,
        let answer = await model.lookUpShell("")
      {
        defaultShell = answer.shell
      }
    }
  }

  /// Asks main which shell the setting starts. Only the answer to the latest question shows.
  private func lookUpShell() async {
    latestLookup += 1
    let thisLookup = latestLookup
    let setting = model.preferences.shell ?? ""
    let answer = await model.lookUpShell(setting)
    if setting.isEmpty, let answer {
      defaultShell = answer.shell
    }
    if thisLookup == latestLookup {
      lookup = answer
    }
  }
}

/// The choice of the terminal font: a font of the list matches its name or its alias.
enum TerminalFontChoice {
  static func selected(_ fontFamily: String) -> String {
    TerminalFonts.all.first { $0.name == fontFamily || $0.alias == fontFamily }?.name ?? fontFamily
  }

  /// The fonts, with the stored one first when it is not one of them.
  static func options(for fontFamily: String) -> [String] {
    let names = TerminalFonts.all.map(\.name)
    let current = selected(fontFamily)
    return names.contains(current) ? names : [current] + names
  }
}

/// A field for a number, with a stepper. It saves when the user leaves it, presses Return, or
/// steps.
struct NumberField: View {
  let label: String
  let value: Double
  let range: ClosedRange<Double>
  let commit: (Double) -> Void

  var body: some View {
    HStack {
      TextField(label, value: Binding(get: { value }, set: { commit($0) }), format: .number)
        .labelsHidden()
        .frame(maxWidth: 120)
      Stepper(label, value: Binding(get: { value }, set: { commit($0) }), in: range, step: 1)
        .labelsHidden()
      Spacer()
    }
  }
}
