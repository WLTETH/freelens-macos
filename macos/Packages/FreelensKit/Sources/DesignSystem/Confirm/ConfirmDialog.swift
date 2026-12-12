/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import SwiftUI

/// The content of the confirmation sheet: a warning sign, the question, and the two buttons.
/// Return confirms and Escape cancels.
struct ConfirmDialog: View {
  let request: ConfirmRequest
  let presenter: ConfirmPresenter

  var body: some View {
    VStack(alignment: .leading, spacing: 20) {
      HStack(alignment: .top, spacing: 16) {
        Image(systemName: "exclamationmark.triangle.fill")
          .font(.largeTitle)
          .foregroundStyle(StatusTone.softError.fill)
          .accessibilityHidden(true)
        Text(request.message)
          .frame(maxWidth: .infinity, alignment: .leading)
          .fixedSize(horizontal: false, vertical: true)
          .textSelection(.enabled)
      }
      HStack(spacing: 8) {
        Spacer()
        Button(request.labelCancel, role: .cancel) {
          Task { await presenter.cancelRequest() }
        }
        .keyboardShortcut(.cancelAction)
        Button(role: request.okRole) {
          Task { await presenter.confirmRequest() }
        } label: {
          ZStack {
            Text(request.labelOk).opacity(presenter.isSaving ? 0 : 1)
            if presenter.isSaving {
              ProgressView().controlSize(.small)
            }
          }
        }
        .keyboardShortcut(.defaultAction)
        .buttonStyle(.borderedProminent)
        .tint(request.okRole == .destructive ? .red : nil)
        .disabled(presenter.isSaving)
        .accessibilityLabel(request.labelOk)
        .accessibilityValue(presenter.isSaving ? "In progress" : "")
      }
    }
    .padding(24)
    .frame(minWidth: 360, idealWidth: 440, maxWidth: 560)
    .interactiveDismissDisabled()
  }
}

extension View {
  /// Shows the confirmations of the presenter as a sheet over this view.
  public func confirmDialog(_ presenter: ConfirmPresenter) -> some View {
    sheet(
      item: Binding(
        get: { presenter.request },
        set: { newValue in
          if newValue == nil, presenter.request != nil {
            Task { await presenter.cancelRequest() }
          }
        })
    ) { request in
      ConfirmDialog(request: request, presenter: presenter)
    }
  }
}

#Preview("Confirm dialog") {
  @Previewable @State var presenter = ConfirmPresenter()
  let message: AttributedString = {
    var builder = MessageBuilder()
    builder.plain("Delete Pod ")
    builder.bold("default/nginx-7c5d")
    builder.plain(" from ")
    builder.bold("kind-dev")
    builder.plain("?")
    return builder.message
  }()
  ConfirmDialog(
    request: ConfirmRequest(message: message, labelOk: "Delete", okRole: .destructive),
    presenter: presenter)
}
