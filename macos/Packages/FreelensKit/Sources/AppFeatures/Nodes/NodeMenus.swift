/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import DesignSystem
import Foundation
import KubeKit
import Observation

/// The action of the menu of a node that needs the dock: the shell on the node. The terminal feature
/// sets `open`, as it sets `ResourceActionSlots`; the Shell item shows once it is set.
@MainActor
@Observable
public final class NodeShellActions {
  public static let shared = NodeShellActions()

  /// Opens a terminal on a node in the dock, in a tab titled `Node: <name>` (`createTerminalTab({ title, node })`).
  /// The arguments are the cluster and the name of the node.
  public var open: (@MainActor (_ clusterId: String, _ node: String) -> Void)?

  public init() {}
}

/// The items of the menu of a node (`NodeMenu`): Shell, Cordon or Uncordon, Drain or Stop draining.
@MainActor
enum NodeMenus {
  static func items(
    _ node: Node, context: ResourceContext, shell: NodeShellActions = .shared, drains: NodeDrains = .shared
  ) -> [ObjectMenuItem] {
    var items: [ObjectMenuItem] = []
    // The installation of Freelens that drains the node, if one does.
    let drainer = NodeDrainMark.owner(of: node)
    let drainedHere = drainer != nil && drainer == drains.installationId

    if let open = shell.open {
      items.append(
        ObjectMenuItem(id: "node-shell-menu", title: "Shell", systemImage: "terminal") {
          open(context.clusterId, node.name)
          context.hideDetails()
        })
    }

    if node.isUnschedulable {
      // Not while a drain runs: pods could be scheduled back onto the node as they are evicted.
      items.append(
        ObjectMenuItem(
          id: "node-uncordon-menu", title: "Uncordon", systemImage: "play.circle", isDisabled: drainer != nil,
          help: drainer != nil ? "Uncordon is not possible while the node drains" : nil
        ) {
          guard drainer == nil else { return }
          Task { await setUnschedulable(false, node: node, context: context) }
        })
    } else {
      items.append(
        ObjectMenuItem(id: "node-cordon-menu", title: "Cordon", systemImage: "pause.circle") {
          Task { await setUnschedulable(true, node: node, context: context) }
        })
    }

    if drainer != nil {
      // Only the installation that runs the drain can stop it: elsewhere removing the mark would leave its
      // kubectl running.
      items.append(
        ObjectMenuItem(
          id: "node-stop-drain-menu", title: "Stop draining", systemImage: "stop.circle", isDisabled: !drainedHere,
          help: drainedHere ? nil : "Drained by another Freelens"
        ) {
          guard drainedHere else { return }
          Task { await stopDraining(node: node, context: context, drains: drains) }
        })
    } else {
      items.append(
        ObjectMenuItem(id: "node-drain-menu", title: "Drain", systemImage: "arrow.down.right.and.arrow.up.left") {
          context.confirm.open(
            ConfirmRequest(
              message: WorkloadMenus.message("Are you sure you want to drain ", node.name), labelOk: "Drain Node",
              ok: {
                drains.start(node: node.name, context: context)
                context.hideDetails()
              }))
        })
    }
    return items
  }

  /// The control plane adds or removes the `node.kubernetes.io/unschedulable` taint itself, as it does after
  /// `kubectl cordon`.
  static func setUnschedulable(_ unschedulable: Bool, node: Node, context: ResourceContext) async {
    do {
      _ = try await context.session.nodes.patch(node, body: patch(unschedulable: unschedulable), strategy: .merge)
    } catch {
      let verb = unschedulable ? "cordon" : "uncordon"
      context.resources.notifications?.showError(
        "Failed to \(verb) node \(node.name): \(ResourceErrors.message(error))")
    }
  }

  static func patch(unschedulable: Bool) -> Data {
    Data(#"{"spec":{"unschedulable":\#(unschedulable)}}"#.utf8)
  }

  static func stopDraining(node: Node, context: ResourceContext, drains: NodeDrains) async {
    await drains.stop(node: node.name, context: context)
  }
}
