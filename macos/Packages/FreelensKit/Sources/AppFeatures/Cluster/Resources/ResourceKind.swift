/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import DesignSystem
import Foundation
import KubeKit
import Observation
import SwiftUI

/// What the app knows of one kind of object: where it lives, how its store is made, the sections of
/// its details and the items of its menu. A list page and the details panel use the same kind, so
/// that a row and the details of its object offer the same actions.
@MainActor
public struct ResourceKind<T: KubeModel> {
  public var resource: KubeResource
  /// The options of the store of the kind, used when the store is made.
  public var storeOptions: KubeObjectStore<T>.Options
  /// The order of the store; `nil` orders by name.
  public var storeOrder: (@Sendable (T, T) -> Bool)?
  /// The sections of the details of an object, between the metadata and the events of the object
  /// (the detail items of the kind in the Electron app).
  public var details: ((T, ResourceContext) -> AnyView)?
  /// The actions of the kind, such as Logs or Scale, before the built-in Edit and delete items
  /// (`kubeObjectMenuItems` of the kind).
  public var menuItems: ((T, ResourceContext) -> [ObjectMenuItem])?
  /// The facts that decide which delete modes the menu offers. Pods give their phase and containers.
  public var deletable: (T) -> DeletableObject
  /// Offers Edit, which opens the object in the editor of the dock.
  public var isEditable: Bool
  /// Offers the delete modes.
  public var isRemovable: Bool
  /// Shows the events of the object at the end of its details.
  public var showsEvents: Bool
  /// Runs after a plain delete of an object, from its menu or from the list, such as the namespace
  /// store dropping the namespace from the selected ones (`remove` of a store).
  public var didDelete: (@MainActor (T, ClusterSession) -> Void)?
  /// Deletes an object that the list removes with the other selected rows, when the kind does more
  /// than a plain delete (`removeItems` of a store). It does the whole delete.
  public var removeRow: (@MainActor (T, ClusterSession) async throws -> Void)?
  /// The objects a list shows without listing them from the cluster, for a session that has them
  /// already (the namespaces the user limited the cluster to). `nil` lists the kind as usual.
  public var staticItems: (@MainActor (ClusterSession) -> [T]?)?

  public init(
    _ type: T.Type = T.self, resource: KubeResource = T.resource, storeOptions: KubeObjectStore<T>.Options = .init(),
    storeOrder: (@Sendable (T, T) -> Bool)? = nil, details: ((T, ResourceContext) -> AnyView)? = nil,
    menuItems: ((T, ResourceContext) -> [ObjectMenuItem])? = nil,
    deletable: ((T) -> DeletableObject)? = nil, isEditable: Bool = true, isRemovable: Bool = true,
    showsEvents: Bool = true, didDelete: (@MainActor (T, ClusterSession) -> Void)? = nil,
    removeRow: (@MainActor (T, ClusterSession) async throws -> Void)? = nil,
    staticItems: (@MainActor (ClusterSession) -> [T]?)? = nil
  ) {
    self.resource = resource
    self.storeOptions = storeOptions
    self.storeOrder = storeOrder
    self.details = details
    self.menuItems = menuItems
    self.deletable = deletable ?? { DeletableObject(generic: $0) }
    self.isEditable = isEditable
    self.isRemovable = isRemovable
    self.showsEvents = showsEvents
    self.didDelete = didDelete
    self.removeRow = removeRow
    self.staticItems = staticItems
  }

  /// The store of the kind in a session, the same one for every page.
  public func store(in session: ClusterSession) -> KubeObjectStore<T> {
    session.stores.store(of: T.self, resource: resource, options: storeOptions, order: storeOrder)
  }

  /// The menu of an object: the items of the kind, then Edit and the delete modes, as `KubeObjectMenu`.
  public func menu(for object: T, context: ResourceContext) -> [ObjectMenuItem] {
    let reference = ResourceObjectRef(object, resource: resource, clusterId: context.clusterId)
    let edit = context.actions.edit
    return ObjectMenuItems.standard(
      for: deletable(object), clusterName: context.clusterName, isEditable: isEditable && edit != nil,
      isRemovable: isRemovable, confirm: context.confirm, extraItems: menuItems?(object, context) ?? [],
      hideDetails: { context.hideDetails() },
      onEdit: { edit?(reference) },
      onDelete: { [resource, didDelete] mode in
        try await ResourceDelete.delete(object, resource: resource, mode: mode, client: context.session.client)
        if mode == .delete { didDelete?(object, context.session) }
      })
  }
}

extension DeletableObject {
  /// The facts of any object but a pod: whether it is terminating, and whether it has finalizers.
  public init<T: KubeModel>(generic object: T) {
    self.init(
      kind: object.kind ?? "", namespace: object.namespace, name: object.name,
      isTerminating: object.metadata.deletionTimestamp != nil, hasFinalizers: !object.finalizers.isEmpty)
  }
}

/// An object that an action of the dock or of a dialog works on, such as the editor or a shell.
public struct ResourceObjectRef: Hashable, Sendable {
  public var clusterId: String
  public var resource: KubeResource
  public var kind: String
  public var apiVersion: String
  public var name: String
  public var namespace: String?
  public var selfLink: String
  public var uid: String?

  public init<T: KubeModel>(_ object: T, resource: KubeResource = T.resource, clusterId: String) {
    self.clusterId = clusterId
    self.resource = resource
    kind = object.kind ?? resource.kind
    apiVersion = object.apiVersion ?? ResourceLink.apiVersion(of: resource)
    name = object.name
    namespace = object.namespace
    selfLink = object.selfLink ?? resource.selfLink(name: object.name, namespace: object.namespace)
    uid = object.uid
  }
}

/// The actions that other features provide to the menus of every kind. Each is `nil` until the
/// feature that does it sets it; the kit offers Edit only once `edit` is set. The menus of the kinds
/// call the others: the menu of a pod offers Logs once `logs` is set.
@MainActor
@Observable
public final class ResourceActionSlots {
  /// Opens the object in the editor of the dock (`createEditResourceTab`).
  public var edit: (@MainActor (ResourceObjectRef) -> Void)?
  /// Opens the logs of a container of a pod, or of the pods of a workload, in the dock. The second
  /// value is the container, `nil` for the default one.
  public var logs: (@MainActor (ResourceObjectRef, String?) -> Void)?
  /// Opens a shell in a container of a pod in the dock.
  public var shell: (@MainActor (ResourceObjectRef, String?) -> Void)?
  /// Attaches to a container of a pod in the dock.
  public var attach: (@MainActor (ResourceObjectRef, String?) -> Void)?
  /// Creates a debug container of a pod of a cluster and attaches to it, in the dock.
  var debug: (@MainActor (String, DebugContainerSpec) -> Void)?
  /// Opens the dialog that forwards a port of a pod or a service. The second value is the port.
  public var portForward: (@MainActor (ResourceObjectRef, Int?) -> Void)?

  public init() {}
}

/// How the menu removes an object (`kubeObjectDeleteService`).
public enum ResourceDelete {
  public static func delete<T: KubeObject>(
    _ object: T, resource: KubeResource, mode: DeleteMode, client: KubeClient
  ) async throws {
    switch mode {
    case .delete:
      try await client.delete(T.self, resource: resource, name: object.name, namespace: object.namespace)
    case .forceDelete:
      try await client.delete(
        T.self, resource: resource, name: object.name, namespace: object.namespace,
        deleteOptions: KubeDeleteOptions(gracePeriodSeconds: 0, propagationPolicy: .background))
    case .forceFinalize:
      _ = try await client.patch(
        T.self, resource: resource, name: object.name, namespace: object.namespace,
        body: Data(#"{"metadata":{"finalizers":[]}}"#.utf8), strategy: .merge)
    }
  }
}
