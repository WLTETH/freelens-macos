/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import DesignSystem
import SwiftUI

/// The add cluster page: a kubeconfig pasted into an editor, the errors of its validation, and
/// the button that adds its contexts as clusters.
struct AddClusterView: View {
  let shell: ShellModel
  @State private var model: AddClusterModel

  init(shell: ShellModel) {
    self.shell = shell
    _model = State(initialValue: AddClusterModel(shell: shell))
  }

  var body: some View {
    SettingPageFrame(navigator: shell.navigator) {
      VStack(alignment: .leading, spacing: 12) {
        Text("Add Clusters from Kubeconfig")
          .font(.title2.weight(.semibold))
          .accessibilityAddTraits(.isHeader)
        Text(intro)
          .fixedSize(horizontal: false, vertical: true)
        PlainTextEditor(text: $model.customConfig, focusesOnAppear: true, accessibilityLabel: "Kubeconfig")
          .frame(minHeight: 300, idealHeight: 450, maxHeight: 600)
          .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
          .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.separator))
        if !model.allErrors.isEmpty {
          VStack(alignment: .leading, spacing: 4) {
            Text("KubeConfig Yaml Validation Errors:")
              .font(.headline)
            ForEach(Array(model.allErrors.enumerated()), id: \.offset) { _, error in
              Text(error)
                .foregroundStyle(StatusTone.error.text)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
            }
          }
          .accessibilityElement(children: .combine)
        }
        HStack {
          Spacer()
          Button {
            Task { await model.addClusters() }
          } label: {
            if model.isWaiting {
              ProgressView().controlSize(.small)
                .accessibilityLabel("Adding")
            } else {
              Text(model.addLabel)
            }
          }
          .buttonStyle(.borderedProminent)
          .disabled(model.contexts.isEmpty || model.isWaiting)
          .help(model.contexts.isEmpty ? "Paste in at least one cluster to add." : "")
        }
      }
    }
  }

  private var intro: AttributedString {
    var text = AttributedString("Clusters added here are ")
    var not = AttributedString("not")
    not.inlinePresentationIntent = .stronglyEmphasized
    text.append(not)
    text.append(AttributedString(" merged into the "))
    var path = AttributedString("~/.kube/config")
    path.inlinePresentationIntent = .code
    text.append(path)
    text.append(AttributedString(" file. "))
    var link = AttributedString("Read more about adding clusters.")
    link.link = URL(string: "https://kubernetes.io/docs/concepts/configuration/organize-cluster-access-kubeconfig/")
    text.append(link)
    return text
  }
}
