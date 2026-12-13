/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import SwiftUI

/// Adds a web link: its address, then an optional name, as `WeblinkAddCommand` asks for them.
/// Return in the address field moves to the name once the address is valid; Return in the name
/// field adds the link. Escape cancels.
struct WeblinkAddSheet: View {
  let onAdd: (_ name: String, _ url: String) -> Void
  let onCancel: () -> Void

  @State private var url = ""
  @State private var name = ""
  @State private var isDirty = false
  @FocusState private var focus: Field?

  enum Field { case url, name }

  /// `isUrl`: the text is an absolute URL, as `new URL(value)` accepts it.
  static func isValidURL(_ text: String) -> Bool {
    guard let colon = text.firstIndex(of: ":"), colon > text.startIndex else { return false }
    let scheme = text[..<colon]
    guard let first = scheme.first, first.isASCII, first.isLetter,
      scheme.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || "+-.".contains($0)) })
    else { return false }
    return URLComponents(string: text) != nil
  }

  private var isValid: Bool { Self.isValidURL(url) }

  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      Text("Add Web Link")
        .font(.headline)
      Form {
        TextField("URL", text: $url, prompt: Text("Link URL"))
          .focused($focus, equals: .url)
          .onChange(of: url) { isDirty = true }
          .onSubmit {
            isDirty = true
            if isValid { focus = .name }
          }
        if isDirty, !url.isEmpty, !isValid {
          Text("Wrong url format")
            .font(.callout)
            .foregroundStyle(.red)
        }
        TextField("Name", text: $name, prompt: Text("Name (optional)"))
          .focused($focus, equals: .name)
          .onSubmit(add)
      }
      .formStyle(.columns)
      .textContentType(.URL)
      .autocorrectionDisabled()
      HStack {
        Spacer()
        Button("Cancel", role: .cancel, action: onCancel)
          .keyboardShortcut(.cancelAction)
        Button("Add", action: add)
          .keyboardShortcut(.defaultAction)
          .disabled(!isValid)
      }
    }
    .padding(24)
    .frame(width: 420)
    .onAppear { focus = .url }
  }

  private func add() {
    guard isValid else { return }
    onAdd(name, url)
  }
}

/// The dialogs that the menus of entities open from any page: the confirmations, the dialog that
/// removes a cluster, and the one that adds a web link.
struct CatalogRootComponents: View {
  @Bindable var feature: CatalogFeature

  var body: some View {
    Color.clear
      .confirmDialog(feature.confirm)
      .sheet(item: $feature.deleteCluster) { state in
        DeleteClusterDialog(feature: feature, initial: state)
          .interactiveDismissDisabled(state.isDeleting)
      }
      .sheet(isPresented: $feature.isAddingWeblink) {
        WeblinkAddSheet { name, url in
          feature.weblinks.add(name: name, url: url)
          feature.isAddingWeblink = false
        } onCancel: {
          feature.isAddingWeblink = false
        }
      }
  }
}
