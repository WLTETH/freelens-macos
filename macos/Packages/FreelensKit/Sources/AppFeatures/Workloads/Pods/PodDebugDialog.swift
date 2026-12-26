/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import DesignSystem
import KubeKit
import Observation
import SidecarClient
import SwiftUI

/// The fields of the debug dialog of a pod (`DebugContainerDialogState`).
@MainActor
@Observable
final class PodDebugDialogModel: Identifiable {
  let pod: Pod
  let container: String
  var image: String
  var target: String
  var profile = "general"
  var env = PodDebug.initialEnv
  var custom = PodDebug.initialCustom

  init(pod: Pod, image: String = PodDebug.defaultImage, id: String = PodDebugDialogModel.randomId()) {
    self.pod = pod
    container = "freelens-debug-\(id)"
    self.image = image
    target =
      PodDisplay.defaultContainer(
        in: pod.spec?.containers ?? [], name: \.name, annotations: pod.metadata.annotations)?.name ?? ""
  }

  nonisolated static func randomId() -> String {
    String(UUID().uuidString.lowercased().filter { $0 != "-" }.prefix(8))
  }

  /// The container to create, or why the dialog cannot start it.
  var result: Result<DebugContainerSpec, PodDebug.Invalid> {
    if let reason = PodDebug.unavailableReason(pod) { return .failure(.init(message: reason)) }
    do throws(PodDebug.Invalid) {
      let spec = DebugContainerSpec(
        namespace: pod.metadata.namespace ?? "", pod: pod.name, podUid: pod.uid ?? "", container: container,
        image: image.trimmingCharacters(in: .whitespacesAndNewlines), target: target,
        profile: profile.isEmpty ? nil : profile, env: try PodDebug.environment(env),
        custom: try PodDebug.customSpec(custom))
      if let error = PodDebug.specError(spec) { return .failure(.init(message: error)) }
      return .success(spec)
    } catch {
      return .failure(error)
    }
  }
}

/// The debug dialog that shows, and the views that can present it.
@MainActor
@Observable
final class PodDebugDialogs {
  static let shared = PodDebugDialogs()

  let hosts = SheetHosts()
  var model: PodDebugDialogModel?
  private var start: (@MainActor (DebugContainerSpec) -> Void)?

  /// The image is the one of the settings of the cluster (`debugContainerImage`).
  func open(_ pod: Pod, context: ResourceContext) {
    let messaging = context.resources.messaging
    let clusterId = context.clusterId
    Task {
      let image = await Self.image(of: clusterId, messaging: messaging)
      show(PodDebugDialogModel(pod: pod, image: image)) { spec in
        context.hideDetails()
        context.actions.debug?(clusterId, spec)
      }
    }
  }

  func show(_ model: PodDebugDialogModel, start: @escaping @MainActor (DebugContainerSpec) -> Void) {
    self.start = start
    self.model = model
  }

  func close() {
    model = nil
    start = nil
  }

  func submit() {
    guard case .success(let spec) = model?.result, let start else { return }
    close()
    start(spec)
  }

  static func image(of clusterId: String, messaging: (any ShellMessaging)?) async -> String {
    let answer = try? await messaging?.request(
      ShellChannels.coreStoreState, payload: .string(ClusterChannels.clusterStore))
    if case .array(let clusters)? = answer?["response"]?["clusters"],
      let cluster = clusters.first(where: { $0["id"]?.stringValue == clusterId }),
      let image = cluster["preferences"]?["debugContainerImage"]?.stringValue, !image.isEmpty
    {
      return image
    }
    return PodDebug.defaultImage
  }
}

extension View {
  /// The debug dialog of a pod, on the view that hosts it.
  func podDebugSheet() -> some View {
    modifier(PodDebugSheetHost())
  }
}

private struct PodDebugSheetHost: ViewModifier {
  @State private var dialogs = PodDebugDialogs.shared

  func body(content: Content) -> some View {
    content.modifier(
      SheetHost(
        hosts: dialogs.hosts,
        item: Binding {
          dialogs.model
        } set: {
          if $0 == nil { dialogs.close() }
        }
      ) { PodDebugSheet(model: $0, dialogs: dialogs) })
  }
}

private struct PodDebugSheet: View {
  @Bindable var model: PodDebugDialogModel
  let dialogs: PodDebugDialogs

  var body: some View {
    let result = model.result
    VStack(alignment: .leading, spacing: 10) {
      Text("Debug \(model.pod.name)").font(.headline)
      Picker("Target container", selection: $model.target) {
        ForEach(model.pod.spec?.containers ?? [], id: \.name) { Text($0.name).tag($0.name) }
      }
      TextField("Image", text: $model.image)
      Picker("Profile", selection: $model.profile) {
        Text("kubectl default").tag("")
        ForEach(PodDebug.profiles, id: \.self) { Text($0).tag($0) }
      }
      Text("Environment variables")
      editor($model.env, label: "Environment variables", height: 80)
      Text("Custom container spec")
      editor($model.custom, label: "Custom container spec", height: 140)
      Text(
        "Runs `kubectl debug` in a new terminal tab. The ephemeral container stays in the pod until the pod is deleted. While it runs, Attach in its details connects to it again."
      )
      .foregroundStyle(.secondary)
      .fixedSize(horizontal: false, vertical: true)
      if case .failure(let invalid) = result {
        Text(invalid.message)
          .foregroundStyle(StatusTone.error.text)
          .accessibilityAddTraits(.updatesFrequently)
      }
      HStack {
        Spacer()
        Button("Cancel", role: .cancel) { dialogs.close() }.keyboardShortcut(.cancelAction)
        Button("Start debugging") { dialogs.submit() }
          .keyboardShortcut(.defaultAction)
          .disabled((try? result.get()) == nil)
      }
    }
    .padding(20)
    .frame(width: 520)
  }

  private func editor(_ text: Binding<String>, label: String, height: CGFloat) -> some View {
    PlainTextEditor(text: text, accessibilityLabel: label)
      .frame(height: height)
      .border(.separator)
  }
}
