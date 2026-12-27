/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import AppKit
import SwiftUI

/// The control that selects the namespaces a list shows (`NamespaceSelectFilter`).
///
/// It shows what is selected: "All namespaces", or "Namespace: x" and "Namespaces: x, y". A click
/// opens the list of namespaces with All Namespaces first, and a search field above it. A click on
/// a namespace makes it the only selected one and closes the list; a click with Command held
/// toggles it, so that several can be selected, and the list stays open until Command is released.
/// The check marks show the selected ones.
public struct NamespaceSelectorView: View {
  let selection: NamespaceSelection
  @State private var isOpen = false

  public init(selection: NamespaceSelection) {
    self.selection = selection
  }

  public var body: some View {
    Button {
      if !isOpen { selection.menuOpened() }
      isOpen.toggle()
    } label: {
      HStack(spacing: 4) {
        Image(systemName: "square.3.layers.3d")
        Text(selection.summary)
          .lineLimit(1)
          .truncationMode(.tail)
          .frame(maxWidth: 260)
        Image(systemName: "chevron.down").font(.caption2)
      }
    }
    .help(selection.summary)
    .accessibilityLabel("Namespaces")
    .accessibilityValue(selection.summary)
    .popover(isPresented: $isOpen, arrowEdge: .bottom) {
      NamespaceOptionsList(selection: selection, close: { isOpen = false })
    }
  }
}

private struct NamespaceOptionsList: View {
  let selection: NamespaceSelection
  let close: () -> Void
  @State private var search = ""
  @State private var monitor: Any?

  var body: some View {
    VStack(spacing: 0) {
      TextField("Search", text: $search)
        .textFieldStyle(.roundedBorder)
        .accessibilityLabel("Search namespaces")
        .padding(8)
      Divider()
      ScrollView {
        VStack(alignment: .leading, spacing: 0) {
          ForEach(selection.options(matching: search), id: \.self) { option in
            Button {
              selection.choose(option, modifierPressed: NSEvent.modifierFlags.contains(.command))
              if !selection.didToggle { close() }
            } label: {
              HStack(spacing: 6) {
                switch option {
                case .all:
                  Text("All Namespaces")
                case .namespace(let name):
                  Image(systemName: "square.3.layers.3d").imageScale(.small)
                  Text(name).lineLimit(1)
                }
                Spacer(minLength: 12)
                if selection.isSelected(option) {
                  Image(systemName: "checkmark")
                    .imageScale(.small)
                    .accessibilityLabel("Selected")
                }
              }
              .padding(.horizontal, 10)
              .padding(.vertical, 5)
              .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(selection.isSelected(option) ? .isSelected : [])
          }
        }
        .padding(.vertical, 4)
      }
    }
    .frame(minWidth: 220, maxHeight: 360)
    .fixedSize(horizontal: true, vertical: false)
    .onAppear {
      monitor = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { event in
        if !event.modifierFlags.contains(.command), selection.modifierReleased() { close() }
        return event
      }
    }
    .onDisappear {
      if let monitor { NSEvent.removeMonitor(monitor) }
      monitor = nil
    }
  }
}
