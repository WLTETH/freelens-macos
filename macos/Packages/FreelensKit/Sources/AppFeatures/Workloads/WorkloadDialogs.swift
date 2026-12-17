/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import AppKit
import DesignSystem
import Foundation
import Observation
import SwiftUI

/// Shows a view as a sheet of the key window, for the dialogs of the workload menus.
@MainActor
enum WorkloadSheet {
  static func present<Content: View>(@ViewBuilder _ content: @escaping (_ dismiss: @escaping () -> Void) -> Content) {
    guard let window = NSApp.keyWindow ?? NSApp.mainWindow else { return }
    let panel = NSPanel(
      contentRect: NSRect(x: 0, y: 0, width: 420, height: 200), styleMask: [.titled], backing: .buffered, defer: false)
    let dismiss: () -> Void = { [weak window, weak panel] in
      guard let window, let panel else { return }
      window.endSheet(panel)
    }
    panel.contentViewController = NSHostingController(rootView: content(dismiss))
    window.beginSheet(panel)
  }
}

// MARK: Scale

/// The state of the scale dialog (`DeploymentScaleDialog`, `StatefulSetScaleDialog` and
/// `ReplicaSetScaleDialog`): the replicas now, the replicas wanted, and the call that changes them.
@MainActor
@Observable
final class WorkloadScaleModel {
  let kindName: String
  let name: String
  private(set) var isReady = false
  private(set) var currentReplicas = 0
  var desiredReplicas = 0
  private(set) var error: String?

  @ObservationIgnored private let loadReplicas: @MainActor () async throws -> Int
  @ObservationIgnored private let scaleTo: @MainActor (Int) async throws -> Void

  init(
    kindName: String, name: String, loadReplicas: @escaping @MainActor () async throws -> Int,
    scale: @escaping @MainActor (Int) async throws -> Void
  ) {
    self.kindName = kindName
    self.name = name
    self.loadReplicas = loadReplicas
    scaleTo = scale
  }

  var scaleMax: Int { WorkloadLogic.scaleMax(current: currentReplicas) }
  var showsWarning: Bool { WorkloadLogic.scaleWarning(current: currentReplicas, desired: desiredReplicas) }

  /// `onOpen`: reads the replicas now, which are also the replicas wanted at first.
  func load() async {
    do {
      currentReplicas = try await loadReplicas()
      desiredReplicas = currentReplicas
      isReady = true
    } catch {
      self.error = ResourceErrors.message(error)
    }
  }

  func up() { desiredReplicas = min(scaleMax, desiredReplicas + 1) }
  func down() { desiredReplicas = max(0, desiredReplicas - 1) }

  /// Scales when the number changed. Returns whether the dialog can close.
  func scale() async -> Bool {
    do {
      if currentReplicas != desiredReplicas { try await scaleTo(desiredReplicas) }
      return true
    } catch {
      self.error = ResourceErrors.message(error)
      return false
    }
  }
}

struct WorkloadScaleDialog: View {
  @Bindable var model: WorkloadScaleModel
  let dismiss: () -> Void

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      Text("Scale \(model.kindName) \(model.name)")
        .font(.headline)
      Text("Current replica scale: \(model.currentReplicas)")
        .accessibilityIdentifier("current-scale")
      HStack(spacing: 12) {
        Text("Desired number of replicas: \(model.desiredReplicas)")
          .accessibilityIdentifier("desired-scale")
        Slider(
          value: Binding {
            Double(model.desiredReplicas)
          } set: {
            model.desiredReplicas = Int($0)
          },
          in: 0...Double(model.scaleMax), step: 1
        ) {
          Text("Desired number of replicas")
        }
        .disabled(!model.isReady)
        Button("Fewer replicas", systemImage: "minus.circle") { model.down() }
          .labelStyle(.iconOnly)
          .buttonStyle(.borderless)
          .disabled(!model.isReady)
        Button("More replicas", systemImage: "plus.circle") { model.up() }
          .labelStyle(.iconOnly)
          .buttonStyle(.borderless)
          .disabled(!model.isReady)
      }
      if model.showsWarning {
        Label(
          "High number of replicas may cause cluster performance issues", systemImage: "exclamationmark.triangle.fill"
        )
        .foregroundStyle(StatusTone.warning.text)
        .accessibilityIdentifier("warning")
      }
      if let error = model.error {
        Text(error).foregroundStyle(StatusTone.error.text)
      }
      HStack {
        Spacer()
        Button("Cancel", role: .cancel, action: dismiss)
          .keyboardShortcut(.cancelAction)
        Button("Scale") {
          Task { if await model.scale() { dismiss() } }
        }
        .keyboardShortcut(.defaultAction)
        .disabled(!model.isReady)
      }
    }
    .padding(20)
    .frame(width: 460)
    .task { await model.load() }
  }
}

// MARK: Trigger

/// The state of the dialog that runs a cron job once (`CronJobTriggerDialog`).
@MainActor
@Observable
final class WorkloadTriggerModel {
  static let maxLength = 63
  let cronJobName: String
  var jobName: String
  private(set) var error: String?
  private(set) var isRunning = false

  @ObservationIgnored private let triggerJob: @MainActor (String) async throws -> Void

  /// - Parameter suffix: The five characters that end the suggested name.
  init(
    cronJobName: String, suffix: String = WorkloadTriggerModel.randomSuffix(),
    trigger: @escaping @MainActor (String) async throws -> Void
  ) {
    self.cronJobName = cronJobName
    jobName = String("\(cronJobName)-manual-\(suffix)".prefix(Self.maxLength))
    triggerJob = trigger
  }

  static func randomSuffix() -> String {
    String((0..<5).map { _ in "0123456789abcdefghijklmnopqrstuvwxyz".randomElement()! })
  }

  /// The `systemName` validator: lowercase DNS labels separated by dots.
  static func isSystemName(_ value: String) -> Bool {
    value.range(of: #"^[a-z0-9]([-a-z0-9]*[a-z0-9])?(\.[a-z0-9]([-a-z0-9]*[a-z0-9])?)*$"#, options: .regularExpression)
      != nil
  }

  static let invalidNameMessage =
    "A System Name must be lowercase DNS labels separated by dots. DNS labels are alphanumerics and dashes enclosed by alphanumerics."

  /// What is wrong with the name, if anything.
  var validationMessage: String? {
    let name = jobName.trimmingCharacters(in: .whitespaces)
    if name.isEmpty { return "This field is required" }
    if name.count > Self.maxLength { return "Maximum length is \(Self.maxLength)" }
    return Self.isSystemName(name) ? nil : Self.invalidNameMessage
  }

  /// Creates the job. Returns whether the dialog can close.
  func trigger() async -> Bool {
    guard validationMessage == nil else { return false }
    isRunning = true
    defer { isRunning = false }
    do {
      try await triggerJob(jobName.trimmingCharacters(in: .whitespaces))
      return true
    } catch {
      self.error = ResourceErrors.message(error)
      return false
    }
  }
}

struct WorkloadTriggerDialog: View {
  @Bindable var model: WorkloadTriggerModel
  let dismiss: () -> Void

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      Text("Trigger CronJob \(model.cronJobName)")
        .font(.headline)
      Text("Job name:")
      TextField("Job name", text: lowercased, prompt: Text(model.jobName))
        .labelsHidden()
        .textFieldStyle(.roundedBorder)
        .onSubmit { run() }
      if let message = model.validationMessage {
        Text(message).font(.caption).foregroundStyle(StatusTone.error.text)
      }
      if let error = model.error {
        Text(error).foregroundStyle(StatusTone.error.text)
      }
      HStack {
        Spacer()
        Button("Cancel", role: .cancel, action: dismiss)
          .keyboardShortcut(.cancelAction)
        Button("Trigger", action: run)
          .keyboardShortcut(.defaultAction)
          .disabled(model.validationMessage != nil || model.isRunning)
      }
    }
    .padding(20)
    .frame(width: 460)
  }

  private var lowercased: Binding<String> {
    Binding {
      model.jobName
    } set: {
      model.jobName = $0.lowercased()
    }
  }

  private func run() {
    Task { if await model.trigger() { dismiss() } }
  }
}
