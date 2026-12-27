/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import DesignSystem
import Observation
import SwiftUI

/// The fields of the dialog of a forward.
@MainActor
@Observable
final class PortForwardDialogModel {
  var address: String
  var portText: String
  var useHttps: Bool
  var openInBrowser: Bool
  private(set) var isSubmitting = false
  /// The local port of the forward when the dialog opened; 0 for a forward that has none yet.
  let currentPort: Int
  /// Whether the dialog changes a forward that is in the list, rather than adds one.
  let isModify: Bool

  init(data: PortForwardDialogData, isModify: Bool) {
    address = data.forward.address
    currentPort = data.forward.forwardPort
    portText = data.forward.forwardPort == 0 ? "" : String(data.forward.forwardPort)
    useHttps = data.useHttps
    openInBrowser = data.openInBrowser
    self.isModify = isModify
  }

  /// The local port the text names: 0 for no text, which asks for any free port. `nil` for a text
  /// that is no port (`min` 0 and `max` 65535 of the input).
  var desiredPort: Int? {
    let text = portText.trimmingCharacters(in: .whitespaces)
    if text.isEmpty { return 0 }
    guard text.allSatisfy(\.isASCII), text.allSatisfy(\.isNumber), let port = Int(text), (0...65535).contains(port)
    else { return nil }
    return port
  }

  var isValid: Bool { desiredPort != nil }

  /// "Start" for a new forward, "Modify" for one that has a local port.
  var submitLabel: String { isModify || currentPort != 0 ? "Modify" : "Start" }

  func submit(data: PortForwardDialogData, service: PortForwardService) async {
    guard let port = desiredPort, !isSubmitting else { return }
    isSubmitting = true
    await service.submit(data, address: address, desiredPort: port, useHttps: useHttps, openInBrowser: openInBrowser)
    isSubmitting = false
  }
}

/// "Port Forwarding for <name>": the addresses to listen on, the local port, the protocol, and
/// whether to open the browser (`PortForwardDialog`).
struct PortForwardDialog: View {
  let data: PortForwardDialogData
  let service: PortForwardService
  @State private var model: PortForwardDialogModel

  init(data: PortForwardDialogData, service: PortForwardService, isModify: Bool) {
    self.data = data
    self.service = service
    _model = State(initialValue: PortForwardDialogModel(data: data, isModify: isModify))
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      Text("Port Forwarding for \(data.forward.name)")
        .font(.title3.weight(.semibold))
        .padding([.top, .horizontal], 20)
        .padding(.bottom, 8)
      Form {
        LabeledContent("Addresses to listen on (comma separated):") {
          HStack {
            TextField("Addresses", text: $model.address, prompt: Text("localhost"))
              .labelsHidden()
              .accessibilityIdentifier("port-forward-address")
            Image(systemName: "info.circle")
              .foregroundStyle(.secondary)
              .help(Self.addressHelp)
              .accessibilityLabel("About the addresses")
              .accessibilityHint(Self.addressHelp)
          }
        }
        LabeledContent("Local port to forward from:") {
          TextField("Local port", text: $model.portText, prompt: Text("Random"))
            .labelsHidden()
            .multilineTextAlignment(.trailing)
            .accessibilityIdentifier("port-forward-local-port")
        }
        if !model.isValid {
          Text("The local port is a number from 0 to 65535.")
            .font(.caption)
            .foregroundStyle(StatusTone.error.text)
        }
        Toggle("https", isOn: $model.useHttps)
          .accessibilityIdentifier("port-forward-https")
        Toggle("Open in Browser", isOn: $model.openInBrowser)
          .accessibilityIdentifier("port-forward-open")
      }
      .formStyle(.grouped)
      HStack {
        Spacer()
        Button("Cancel", role: .cancel) { service.closeDialog() }
          .keyboardShortcut(.cancelAction)
        Button {
          Task { await model.submit(data: data, service: service) }
        } label: {
          if model.isSubmitting { ProgressView().controlSize(.small) } else { Text(model.submitLabel) }
        }
        .keyboardShortcut(.defaultAction)
        .disabled(!model.isValid || model.isSubmitting)
      }
      .padding(20)
    }
    .frame(minWidth: 460)
  }

  static let addressHelp =
    "Only accepts IP addresses or localhost as a value. When localhost is supplied, kubectl will try to bind on both 127.0.0.1 and ::1 and will fail if neither of these addresses are available to bind."
}

/// Shows the dialog of the forwards on the page of a cluster, and starts the saved forwards when the
/// frame of the cluster opens, as the Electron frame does.
struct PortForwardHost: ViewModifier {
  let context: ResourceContext

  func body(content: Content) -> some View {
    let service = context.resources.portForwards
    content
      .sheet(
        item: Binding {
          service.dialog.flatMap { $0.clusterId == context.clusterId ? $0 : nil }
        } set: { data in
          if data == nil { service.closeDialog() }
        }
      ) { data in
        PortForwardDialog(
          data: data, service: service, isModify: service.existingStore(clusterId: data.clusterId)?.find(data.forward) != nil)
      }
      .task(id: ObjectIdentifier(context.session)) { await service.activate(context) }
  }
}

extension View {
  /// The dialog and the start of the saved forwards, for the frame that hosts the pages of a cluster.
  func portForwardHost(_ context: ResourceContext) -> some View {
    modifier(PortForwardHost(context: context))
  }
}
