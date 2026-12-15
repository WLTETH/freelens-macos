/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import DesignSystem
import Foundation
import KubeKit
import Observation
import SwiftUI

/// The replication controllers list at `/replication-controllers` and their details
/// (`ReplicationControllers` and `ReplicationControllerDetails` of the Electron app).
@MainActor
enum ReplicationControllersResources {
  static let path = "/replication-controllers"

  static var registrations: [ClusterResourceRegistration] { [.list(path, list)] }

  enum Column {
    static let name = "name"
    static let namespace = "namespace"
    static let desired = "desired"
    static let current = "current"
    static let ready = "ready"
    static let selector = "selector"
  }

  static var kind: ResourceKind<ReplicationController> {
    ResourceKind(
      ReplicationController.self,
      details: { controller, context in
        AnyView(ReplicationControllerDetailsSection(controller: controller, context: context))
      })
  }

  static var list: ResourceList<ReplicationController> {
    ResourceList(
      kind: kind, title: "Replication Controllers", tableId: "workload_replication_controllers",
      searchFilters: [{ $0.searchFields }, { $0.selectorLabels }], isConfigurable: true, columns: columns)
  }

  /// Desired shows the replicas wanted and Current the replicas of the status. The Electron list shows them
  /// the other way round, which is a bug of its cells, so the intended values show here.
  static func desiredText(_ controller: ReplicationController) -> String { String(controller.desiredReplicas) }
  static func currentText(_ controller: ReplicationController) -> String { String(controller.replicas ?? 0) }

  static func columns(_ context: ResourceContext) -> [ResourceColumn<ReplicationController>] {
    [
      .text(id: Column.name, title: "Name", minWidth: 120, idealWidth: 240) { $0.name },
      .namespace(context: context),
      ResourceColumn(
        id: Column.desired, title: "Desired", minWidth: 50, idealWidth: 70,
        sortKey: { .number(Double($0.desiredReplicas)) }
      ) { Text(desiredText($0)) },
      ResourceColumn(
        id: Column.current, title: "Current", minWidth: 50, idealWidth: 70,
        sortKey: { $0.replicas.map { .number(Double($0)) } ?? .none }
      ) { Text(currentText($0)) },
      ResourceColumn(
        id: Column.ready, title: "Ready", minWidth: 50, idealWidth: 70,
        sortKey: { $0.status?.readyReplicas.map { .number(Double($0)) } ?? .none }
      ) { Text(String($0.status?.readyReplicas ?? 0)) },
      ResourceColumn(
        id: Column.selector, title: "Selector", minWidth: 120, idealWidth: 220,
        sortKey: { .list($0.selectorLabels.map { .text($0) }) }
      ) { WorkloadBadgesCell(labels: $0.selectorLabels) },
    ]
  }
}

/// The details of a replication controller, after its metadata: the spec with a slider that scales
/// it, then the status (`ReplicationControllerDetails`).
struct ReplicationControllerDetailsSection: View {
  let controller: ReplicationController
  let context: ResourceContext
  @State private var model: ReplicationControllerScaleModel?

  var body: some View {
    DetailSectionTitle("Spec")
    DetailRow("Replicas") {
      HStack(spacing: 12) {
        Text(String(controller.desiredReplicas))
        Text("Scale").foregroundStyle(.secondary)
        if let model {
          Slider(
            value: Binding {
              Double(model.sliderValue)
            } set: {
              model.sliderValue = Int($0)
            }, in: 0...100, step: 1,
            onEditingChanged: { editing in
              if !editing { Task { await model.commit() } }
            }
          ) {
            Text("Replicas")
          }
          .disabled(model.isDisabled)
        }
      }
    }
    if let error = model?.error {
      Text(error).foregroundStyle(StatusTone.error.text)
    }
    DetailLabelsRow("Selectors", labels: controller.selectorLabels)
    DetailSectionTitle("Status")
    DetailRow("Replicas", value: controller.replicas.map(String.init))
    DetailRow("Available Replicas", value: controller.availableReplicas.map(String.init))
    DetailRow("Labeled Replicas", value: controller.labeledReplicas.map(String.init))
    DetailRow("Controller Generation", value: controller.observedGeneration.map(String.init))
    DetailRow("Minimum Pod Readiness", value: "\(controller.minReadySeconds) seconds")
      .task(id: controller.id) { makeModel() }
      .onChange(of: controller.desiredReplicas) { model?.sync(to: controller.desiredReplicas) }
  }

  private func makeModel() {
    let client = context.session.client
    let controller = controller
    model = ReplicationControllerScaleModel(replicas: controller.desiredReplicas) { replicas in
      try await WorkloadActions.scale(controller, to: replicas, client: client)
    }
  }
}

/// The slider of the replication controller details: it scales when the user lets go, and goes
/// back to the replicas wanted when the scale fails.
@MainActor
@Observable
final class ReplicationControllerScaleModel {
  var sliderValue: Int
  private(set) var isDisabled = false
  private(set) var error: String?
  @ObservationIgnored private var desired: Int
  @ObservationIgnored private let scaleTo: @MainActor (Int) async throws -> Void

  init(replicas: Int, scale: @escaping @MainActor (Int) async throws -> Void) {
    sliderValue = replicas
    desired = replicas
    scaleTo = scale
  }

  /// The replicas wanted changed in the cluster.
  func sync(to replicas: Int) {
    desired = replicas
    if !isDisabled { sliderValue = replicas }
  }

  func commit() async {
    isDisabled = true
    error = nil
    defer { isDisabled = false }
    do {
      try await scaleTo(sliderValue)
    } catch {
      sliderValue = desired
      self.error = ResourceErrors.message(error)
    }
  }
}
