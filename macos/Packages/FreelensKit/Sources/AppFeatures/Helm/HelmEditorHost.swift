/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import DesignSystem
import Foundation
import Observation
import SwiftUI

/// Where the install, the upgrade and the rollback of a page open: a sheet, or the dock once
/// `HelmEditorSlots` has an opener for it.
@MainActor
@Observable
final class HelmEditorHost {
  var install: HelmInstallModel?
  var upgrade: HelmUpgradeModel?
  var rollback: HelmRollbackModel?

  init() {}

  /// Opens the install of a chart (`createInstallChartTab`). The release it makes is named in a
  /// notification, and the button of the result opens it.
  func present(install model: HelmInstallModel, context: ResourceContext, slots: HelmEditorSlots = .shared) {
    model.onInstalled = { update in
      context.resources.notifications?.showSuccess("Chart Release \(update.name) successfully created.")
    }
    model.onShowRelease = { update in
      context.navigate(toPage: HelmRoutes.release(namespace: update.namespace, name: update.name))
    }
    if let open = slots.openInstall {
      open(model)
    } else {
      model.close = { [weak self] in self?.install = nil }
      install = model
    }
  }

  /// Opens the upgrade of a release (`createUpgradeChartTab`). `upgraded` runs after an upgrade, to
  /// load the releases again.
  func present(
    upgrade model: HelmUpgradeModel, context: ResourceContext, upgraded: @escaping @MainActor () async -> Void,
    slots: HelmEditorSlots = .shared
  ) {
    model.onUpgraded = { _ in
      context.resources.notifications?.showSuccess(
        "Release \(model.release.name) successfully upgraded to version \(model.selectedVersion?.version ?? "")")
      Task { await upgraded() }
    }
    if let open = slots.openUpgrade {
      open(model)
    } else {
      model.close = { [weak self] in self?.upgrade = nil }
      upgrade = model
    }
  }

  func present(rollback model: HelmRollbackModel) {
    rollback = model
  }
}

extension View {
  /// The sheets of the install, the upgrade and the rollback of a page.
  func helmEditors(context: ResourceContext, api: any HelmAPI, host: HelmEditorHost) -> some View {
    modifier(HelmEditorSheets(host: host, notifications: context.resources.notifications))
  }
}

private struct HelmEditorSheets: ViewModifier {
  @Bindable var host: HelmEditorHost
  let notifications: NotificationStore?

  func body(content: Content) -> some View {
    content
      .sheet(item: $host.install) { model in
        HelmInstallView(model: model, showsCancel: true)
          .frame(minWidth: 720, minHeight: 520)
      }
      .sheet(item: $host.upgrade) { model in
        HelmUpgradeView(model: model, showsCancel: true)
          .frame(minWidth: 720, minHeight: 520)
      }
      .sheet(item: $host.rollback) { model in
        HelmRollbackView(model: model, notifications: notifications) { host.rollback = nil }
      }
  }
}
