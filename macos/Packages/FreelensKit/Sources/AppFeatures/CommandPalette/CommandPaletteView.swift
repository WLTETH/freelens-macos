/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import DesignSystem
import SwiftUI

/// The palette over the page: a field and a list on glass, near the top of the window. Escape or a
/// click outside closes it.
struct CommandPaletteView: View {
  let model: CommandPaletteModel
  @FocusState private var isFocused: Bool

  var body: some View {
    @Bindable var model = model
    VStack(alignment: .leading, spacing: 0) {
      TextField(model.mode?.placeholder ?? "", text: $model.query)
        .textFieldStyle(.plain)
        .font(.title3)
        .padding(12)
        .focused($isFocused)
        .onSubmit { model.submit() }
        .onKeyPress(.downArrow) {
          model.moveHighlight(by: 1)
          return .handled
        }
        .onKeyPress(.upArrow) {
          model.moveHighlight(by: -1)
          return .handled
        }
        .onKeyPress(.escape) {
          model.close()
          return .handled
        }
        .onChange(of: model.query) { model.highlightedIndex = 0 }
        .accessibilityLabel(model.mode?.placeholder ?? "Command palette")
      if model.mode?.isTextInput == true {
        if let error = model.nameError {
          Text(error)
            .font(.caption)
            .foregroundStyle(.red)
            .padding(.horizontal, 12)
            .padding(.bottom, 4)
        }
        Text("Please provide a new hotbar name (Press \"Enter\" to confirm or \"Escape\" to cancel)")
          .font(.caption)
          .foregroundStyle(.secondary)
          .padding([.horizontal, .bottom], 12)
      } else {
        Divider()
        list
      }
    }
    .frame(width: 600)
    .glassEffect(.regular, in: .rect(cornerRadius: 14))
    .padding(.top, 40)
    .onAppear { isFocused = true }
    .accessibilityElement(children: .contain)
    .accessibilityLabel("Command palette")
    .accessibilityAddTraits(.isModal)
  }

  @ViewBuilder private var list: some View {
    let options = model.visibleOptions
    let highlighted = min(model.highlightedIndex, max(options.count - 1, 0))
    if options.isEmpty {
      Text("No options")
        .foregroundStyle(.secondary)
        .padding(12)
    } else {
      ScrollViewReader { proxy in
        ScrollView {
          LazyVStack(alignment: .leading, spacing: 0) {
            ForEach(Array(options.enumerated()), id: \.element.id) { index, option in
              Button {
                model.choose(option)
              } label: {
                Text(option.label)
                  .frame(maxWidth: .infinity, alignment: .leading)
                  .padding(.horizontal, 12)
                  .padding(.vertical, 6)
                  .background(index == highlighted ? Color.accentColor.opacity(0.25) : .clear)
                  .contentShape(Rectangle())
              }
              .buttonStyle(.plain)
              .id(option.id)
              .accessibilityAddTraits(index == highlighted ? .isSelected : [])
            }
          }
        }
        .frame(maxHeight: 320)
        .onChange(of: highlighted) {
          if options.indices.contains(highlighted) {
            proxy.scrollTo(options[highlighted].id)
          }
        }
      }
    }
  }
}

extension View {
  /// Shows the command palette over this view and opens it with Shift+Cmd+P.
  public func commandPalette(_ model: CommandPaletteModel) -> some View {
    overlay {
      if model.isOpen {
        ZStack(alignment: .top) {
          Color.clear
            .contentShape(Rectangle())
            .onTapGesture { model.close() }
            .accessibilityHidden(true)
          CommandPaletteView(model: model)
            .id(model.mode)
        }
      }
    }
    .background {
      // The menu bar has the same item and shortcut; this one works while the menu has none.
      Button("Command Palette") { model.open() }
        .keyboardShortcut("p", modifiers: [.command, .shift])
        .opacity(0)
        .frame(width: 0, height: 0)
        .accessibilityHidden(true)
    }
    .confirmDialog(model.confirmations)
  }
}
