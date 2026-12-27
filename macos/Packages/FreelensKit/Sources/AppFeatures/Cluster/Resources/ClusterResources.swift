/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import DesignSystem
import Foundation
import KubeKit
import Observation
import SidecarClient
import SwiftUI

/// The pages and kinds of the clusters, and what their lists share: the confirmation of a delete,
/// the actions other features provide, the stored sort of each table, the hidden columns and the
/// search texts.
@MainActor
@Observable
public final class ClusterResources {
  /// The actions of the dock and of the dialogs, which their features set.
  public let actions = ResourceActionSlots()
  public let confirm: ConfirmPresenter
  /// Where the details and dialogs of the kinds show the result of an action.
  public let notifications: NotificationStore?
  /// The port forwards of the clusters: their stores, the dialog and the notifications.
  let portForwards: PortForwardService
  /// The control channel of the sidecar once it is connected, for the kinds that ask main to work.
  public private(set) var messaging: (any ShellMessaging)?
  /// `lens-user-store`, for the hidden columns and the linked search.
  let userStore = SyncedCoreStore(configName: UserPreferencesAccess.configName)
  let tableSettings: ResourceTableSettings
  let searches = ResourceSearches()
  @ObservationIgnored private let pages: [ClusterResourcePage]
  @ObservationIgnored private let kinds: [AnyResourceKind]

  public convenience init(notifications: NotificationStore? = nil, defaults: UserDefaults = .standard) {
    self.init(registrations: ClusterResourcePages.all.flatMap { $0 }, notifications: notifications, defaults: defaults)
  }

  init(registrations: [ClusterResourceRegistration], notifications: NotificationStore?, defaults: UserDefaults) {
    confirm = ConfirmPresenter(notifications: notifications)
    self.notifications = notifications
    portForwards = PortForwardService(notifications: notifications)
    tableSettings = ResourceTableSettings(defaults: defaults)
    pages = registrations.flatMap(\.pages)
    kinds = registrations.flatMap(\.kinds)
    actions.portForward = { [portForwards] object, port in portForwards.openDialog(for: object, port: port) }
  }

  func connect(to messaging: any ShellMessaging) async {
    self.messaging = messaging
    portForwards.messaging = messaging
    await userStore.connect(to: messaging)
  }

  /// The page that shows a path of a cluster: the one whose path starts it with the most segments.
  func page(for path: String) -> ClusterResourcePage? {
    pages.compactMap { page in page.match(path).map { (page, $0) } }.max { $0.1 < $1.1 }?.0
  }

  /// The kind of the object a link names, if the app knows it.
  func kind(for link: ResourceLink) -> AnyResourceKind? {
    kinds.first { link.matches($0.resource) && $0.resource.version == link.version }
      ?? kinds.first { link.matches($0.resource) }
  }

  /// The kind of the object a link names: a registered kind, or else the kind of a custom resource of
  /// the cluster, which no feature registers as its definitions come and go with the cluster.
  func kind(
    for link: ResourceLink, in session: ClusterSession, known: [ClusterState.KnownResource] = []
  ) -> AnyResourceKind? {
    if let kind = kind(for: link) { return kind }
    return session.customResources.resource(for: link, known: known).map {
      AnyResourceKind(CustomResourcesResources.kind(resource: $0))
    }
  }

  /// The kinds the app knows, for the links to other objects: those registered, those of the
  /// stores of the session, and the custom resources of the cluster.
  func knownResources(in session: ClusterSession, known: [ClusterState.KnownResource] = []) -> [KubeResource] {
    kinds.map(\.resource) + session.stores.resources + session.customResources.resources(known: known)
  }

  /// The link of the object of a warning of the overview, which names its kind but not its API
  /// version: the known kind of that name, in the core group first.
  func link(of target: ClusterIssueTarget, in session: ClusterSession) -> ResourceLink? {
    guard !target.kind.isEmpty, !target.name.isEmpty else { return nil }
    let known = knownResources(in: session).filter { $0.kind == target.kind }
    guard let resource = known.first(where: { $0.group.isEmpty }) ?? known.first else { return nil }
    return ResourceLink(resource: resource, name: target.name, namespace: target.namespace)
  }

  // MARK: Table settings

  var preferences: UserPreferencesAccess { UserPreferencesAccess(store: userStore) }

  /// Whether one search text is shared by every list (`persistentSearch`).
  var isSearchLinked: Bool {
    userStore.state?["preferences"]?["persistentSearch"]?.boolValue ?? false
  }

  func setSearchLinked(_ linked: Bool) {
    userStore.update { state in
      var preferences = state["preferences"] ?? .object([:])
      preferences.set("persistentSearch", to: .bool(linked))
      state.set("preferences", to: preferences)
    }
  }
}

/// The frame around a page of resources: the details panel of the cluster and the delete
/// confirmation. The details close when the page changes, as a link to a page drops the
/// `kube-details` parameter.
struct ResourcePageHost: View {
  let context: ResourceContext
  let content: AnyView

  var body: some View {
    let session = context.session
    let link = session.detailsLink.flatMap(ResourceLink.init)
    let kind = link.flatMap {
      context.resources.kind(
        for: $0, in: session, known: context.frame.state(of: context.clusterId).knownResources)
    }
    content
      .detailPanel(
        isPresented: Binding {
          kind != nil
        } set: { shown in
          if !shown { session.detailsLink = nil }
        }
      ) {
        if let link, let kind {
          kind.details(link, context)
            .id(link)
        }
      }
      .confirmDialog(context.confirm)
      .portForwardHost(context)
      .onChange(of: context.page) {
        session.detailsLink = nil
      }
  }
}
