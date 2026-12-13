/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import DesignSystem
import SidecarClient
import SwiftUI

/// What the dialog that removes a cluster knows, as `DeleteClusterDialogState`.
struct DeleteClusterDialogState: Identifiable {
  var clusterId: String
  var clusterName: String
  var kubeConfigPath: String
  var contextName: String
  /// The current context of the kubeconfig of the cluster.
  var currentContext: String
  /// The names of the contexts of the kubeconfig.
  var contexts: [String]
  /// Whether the kubeconfig is one that Freelens keeps, which the add cluster page writes.
  var isInLocalKubeconfig: Bool
  var showContextSwitch: Bool
  var newCurrentContext = ""
  var isDeleting = false

  var id: String { clusterId }

  var isCurrentContext: Bool { currentContext == contextName }

  /// The contexts of the kubeconfig besides that of the cluster.
  var otherContexts: [String] { contexts.filter { $0 != contextName } }

  /// `shouldDeleteBeDisabled`: with other contexts, a switch of the current context needs one.
  var isDeleteDisabled: Bool {
    guard !otherContexts.isEmpty else { return false }
    return showContextSwitch && newCurrentContext.isEmpty
  }

  enum Warning: Equatable {
    case internalKubeconfig, lastContext, currentContext, fileChange

    var text: String {
      switch self {
      case .internalKubeconfig:
        "Are you sure you want to delete it? It can be re-added through the copy/paste mechanism."
      case .lastContext: "This will remove the last context in kubeconfig. There will be no active context."
      case .currentContext:
        "This will remove active context in kubeconfig. Use drop down below to select a different one."
      case .fileChange: "The contents of kubeconfig file will be changed!"
      }
    }
  }

  var warning: Warning {
    if isInLocalKubeconfig { return .internalKubeconfig }
    if otherContexts.isEmpty { return .lastContext }
    if isCurrentContext { return .currentContext }
    return .fileChange
  }

  var message: AttributedString {
    var builder = MessageBuilder()
    builder.plain("Delete the ")
    builder.bold(clusterName)
    if isInLocalKubeconfig {
      builder.plain(" context from Freelens's internal kubeconfig?")
    } else {
      builder.plain(" context from ")
      builder.bold(kubeConfigPath)
      builder.plain("?")
    }
    return builder.message
  }
}

extension CatalogFeature {
  /// The Remove item of a local cluster: reads the kubeconfig of the cluster and opens the dialog.
  func openDeleteClusterDialog(clusterId: String) async {
    do {
      let cluster = try await request("get-cluster-by-id", .string(clusterId))
      guard let path = cluster["kubeConfigPath"]?.stringValue else {
        Self.logger.warning("Cannot delete cluster \(clusterId, privacy: .public): it is not in the store")
        return
      }
      let config = try await request("cluster-kubeconfig-contexts", .string(clusterId))
      if let error = config["error"]?.stringValue {
        Self.logger.error("Failed to parse the kubeconfig of \(clusterId, privacy: .public): \(error, privacy: .public)")
        return
      }
      let userData = try await request("app-paths", .null)["userData"]?.stringValue
      let contextName = cluster["contextName"]?.stringValue ?? ""
      let currentContext = config["currentContext"]?.stringValue ?? ""
      let directory = userData.map { ($0 as NSString).appendingPathComponent("kubeconfigs") }
      deleteCluster = DeleteClusterDialogState(
        clusterId: clusterId, clusterName: cluster["name"]?.stringValue ?? shell.entities[clusterId]?.name ?? "",
        kubeConfigPath: path, contextName: contextName, currentContext: currentContext,
        contexts: (config["contexts"]?.arrayValue ?? []).compactMap { $0["name"]?.stringValue },
        isInLocalKubeconfig: directory.map(path.hasPrefix) ?? false,
        showContextSwitch: currentContext == contextName)
    } catch {
      Self.logger.error("Cannot open the dialog to delete \(clusterId, privacy: .public): \(String(describing: error), privacy: .public)")
    }
  }

  /// Delete Context, as `onDelete` of the Electron dialog.
  func deleteClusterConfirmed(_ state: DeleteClusterDialogState) async {
    deleteCluster?.isDeleting = true
    do {
      _ = try await request("set-cluster-as-deleting", .string(state.clusterId))
    } catch {
      // The Electron dialog stays open with nothing changed.
      deleteCluster?.isDeleting = false
      Self.logger.error("Cannot mark \(state.clusterId, privacy: .public) as deleting: \(String(describing: error), privacy: .public)")
      return
    }
    do {
      var payload: [String: JSONValue] = [
        "clusterId": .string(state.clusterId), "kubeConfigPath": .string(state.kubeConfigPath),
      ]
      if !state.newCurrentContext.isEmpty, state.showContextSwitch {
        payload["newCurrentContext"] = .string(state.newCurrentContext)
      }
      _ = try await request("remove-cluster-context-from-kubeconfig", .object(payload))
      shell.removeFromAllHotbars(state.clusterId)
      _ = try await request("delete-cluster", .string(state.clusterId))
    } catch {
      shell.notifications.showError("Cannot remove cluster, failed to process config file. \(error)")
    }
    _ = try? await request("clear-cluster-as-deleting", .string(state.clusterId))
    deleteCluster = nil
  }
}

/// Asks before Freelens deletes the context of a cluster from its kubeconfig. When the context is
/// the current one, the user picks another to become current.
struct DeleteClusterDialog: View {
  let feature: CatalogFeature
  let initial: DeleteClusterDialogState

  /// The state as it changes while the dialog is open.
  private var state: DeleteClusterDialogState { feature.deleteCluster ?? initial }

  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      Text(state.message)
        .fixedSize(horizontal: false, vertical: true)
      Label {
        Text(state.warning.text)
          .fixedSize(horizontal: false, vertical: true)
      } icon: {
        Image(systemName: "exclamationmark.triangle")
          .foregroundStyle(StatusTone.warning.text)
      }
      if !state.otherContexts.isEmpty {
        Divider()
        Toggle(isOn: showContextSwitch) {
          Text("\(Text("Select current-context").fontWeight(.semibold))\(state.isCurrentContext ? "" : " (optional)")")
        }
        if state.showContextSwitch {
          Picker("New current context", selection: newCurrentContext) {
            Text("Select new context...").tag("")
            ForEach(state.otherContexts, id: \.self) { name in
              Text(name).tag(name)
            }
          }
          .labelsHidden()
        }
      }
      HStack {
        Spacer()
        Button("Cancel", role: .cancel) { feature.deleteCluster = nil }
          .keyboardShortcut(.cancelAction)
        Button(role: .destructive) {
          Task { await feature.deleteClusterConfirmed(state) }
        } label: {
          if state.isDeleting {
            ProgressView().controlSize(.small)
          } else {
            Text("Delete Context")
          }
        }
        .keyboardShortcut(.defaultAction)
        .disabled(state.isDeleteDisabled || state.isDeleting)
      }
    }
    .padding(24)
    .frame(minWidth: 380, idealWidth: 460, maxWidth: 560)
  }

  private var showContextSwitch: Binding<Bool> {
    Binding {
      state.showContextSwitch
    } set: { value in
      // The current context cannot be removed without choosing another one.
      feature.deleteCluster?.showContextSwitch = state.isCurrentContext || value
    }
  }

  private var newCurrentContext: Binding<String> {
    Binding {
      state.newCurrentContext
    } set: { value in
      feature.deleteCluster?.newCurrentContext = value
    }
  }
}
