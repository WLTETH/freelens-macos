/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import SwiftUI

/// One action on an object, such as Edit or Delete.
public struct ObjectMenuItem: Identifiable {
  public let id: String
  public var title: String
  public var systemImage: String
  public var role: ButtonRole?
  public var action: @MainActor () -> Void
  /// The items of a submenu. When there are any, the item opens them instead of running `action`.
  public var children: [ObjectMenuItem]
  /// Shows the item greyed out and does nothing when it is chosen.
  public var isDisabled: Bool
  /// The tooltip of the item; the title by default.
  public var help: String?

  public init(
    id: String, title: String, systemImage: String, role: ButtonRole? = nil, children: [ObjectMenuItem] = [],
    isDisabled: Bool = false, help: String? = nil, action: @escaping @MainActor () -> Void = {}
  ) {
    self.id = id
    self.title = title
    self.systemImage = systemImage
    self.role = role
    self.children = children
    self.isDisabled = isDisabled
    self.help = help
    self.action = action
  }
}

/// How an object is removed. A pod or an object that is already terminating offers other modes
/// than a plain delete.
public enum DeleteMode: String, CaseIterable, Sendable {
  case delete
  case forceDelete = "force_delete"
  case forceFinalize = "force_finalize"

  public var title: String {
    switch self {
    case .delete: "Delete"
    case .forceDelete: "Force Delete"
    case .forceFinalize: "Force Finalize"
    }
  }

  public var systemImage: String {
    switch self {
    case .delete: "trash"
    case .forceDelete: "xmark.bin"
    case .forceFinalize: "trash.circle"
    }
  }
}

/// The facts about an object that decide which delete modes its menu offers.
public struct DeletableObject: Sendable {
  public var kind: String
  public var namespace: String?
  public var name: String
  public var isTerminating: Bool
  public var hasFinalizers: Bool
  /// The status phase of a pod; `nil` for other kinds.
  public var podPhase: String?
  public var terminationGracePeriodSeconds: Int?
  /// Whether a container of the pod is running or waiting.
  public var hasActiveContainers: Bool

  public init(
    kind: String, namespace: String? = nil, name: String, isTerminating: Bool = false, hasFinalizers: Bool = false,
    podPhase: String? = nil, terminationGracePeriodSeconds: Int? = nil, hasActiveContainers: Bool = false
  ) {
    self.kind = kind
    self.namespace = namespace
    self.name = name
    self.isTerminating = isTerminating
    self.hasFinalizers = hasFinalizers
    self.podPhase = podPhase
    self.terminationGracePeriodSeconds = terminationGracePeriodSeconds
    self.hasActiveContainers = hasActiveContainers
  }

  /// The delete modes, in the order the Electron app computes them.
  public var deleteModes: [DeleteMode] {
    kind == "Pod" ? podDeleteModes : genericDeleteModes
  }

  private var isTerminalPhase: Bool {
    podPhase == "Succeeded" || podPhase == "Failed" || podPhase == "Unknown"
  }

  private var podDeleteModes: [DeleteMode] {
    if !isTerminating {
      if isTerminalPhase {
        return [.delete]
      }
      return (terminationGracePeriodSeconds ?? 30) > 0 ? [.forceDelete, .delete] : [.delete]
    }
    if hasFinalizers {
      return [.forceFinalize]
    }
    if isTerminalPhase {
      return [.delete]
    }
    if hasActiveContainers || podPhase == "Running" {
      return [.forceDelete]
    }
    return [.delete]
  }

  private var genericDeleteModes: [DeleteMode] {
    isTerminating && hasFinalizers ? [.forceFinalize] : [.delete]
  }

  /// "Delete Pod **default/nginx** from **kind-dev**?"
  public func deleteMessage(mode: DeleteMode, clusterName: String?) -> AttributedString {
    var builder = MessageBuilder()
    builder.plain("\(mode.title) \(kind) ")
    builder.bold([namespace, name].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: "/"))
    builder.plain(" from ")
    builder.bold(clusterName ?? "")
    builder.plain("?")
    return builder.message
  }
}

public enum ObjectMenuItems {
  /// The built-in actions of an object: Edit, then the delete modes. Each delete asks for
  /// confirmation first.
  ///
  /// - Parameters:
  ///   - extraItems: Actions of the kind or of extensions, which come first.
  ///   - hideDetails: Closes the detail panel. Edit, and a delete the user confirms, close it
  ///     before they run, as in the Electron app.
  ///   - onDelete: Runs after the user confirms.
  @MainActor
  public static func standard(
    for object: DeletableObject, clusterName: String?, isEditable: Bool, isRemovable: Bool,
    confirm: ConfirmPresenter, extraItems: [ObjectMenuItem] = [],
    hideDetails: @escaping @MainActor () -> Void = {},
    onEdit: @escaping @MainActor () -> Void,
    onDelete: @escaping @MainActor (DeleteMode) async throws -> Void
  ) -> [ObjectMenuItem] {
    var builtIn: [ObjectMenuItem] = []
    if isRemovable {
      for mode in object.deleteModes {
        builtIn.append(
          ObjectMenuItem(
            id: "delete-kube-object-\(mode.rawValue)", title: mode.title, systemImage: mode.systemImage,
            role: .destructive,
            action: confirm.withConfirmation(
              ConfirmRequest(
                message: object.deleteMessage(mode: mode, clusterName: clusterName), labelOk: mode.title,
                okRole: .destructive,
                ok: {
                  hideDetails()
                  try await onDelete(mode)
                }))))
      }
    }
    if isEditable {
      builtIn.append(
        ObjectMenuItem(id: "edit-kube-object", title: "Edit", systemImage: "pencil") {
          hideDetails()
          onEdit()
        })
    }
    return extraItems + builtIn.reversed()
  }
}

/// The actions of an object.
///
/// `.menu` shows them behind a button with an ellipsis, for a row of a list. `.toolbar` shows each
/// as an icon button, for the header of the detail panel. `ObjectMenuButtons` gives the bare buttons
/// for a context menu.
public struct ObjectMenu: View {
  public enum Style: Sendable {
    case menu
    case toolbar
  }

  let items: [ObjectMenuItem]
  let style: Style

  public init(items: [ObjectMenuItem], style: Style = .menu) {
    self.items = items
    self.style = style
  }

  public var body: some View {
    switch style {
    case .menu:
      Menu {
        ObjectMenuButtons(items: items)
      } label: {
        Label("Actions", systemImage: "ellipsis")
          .labelStyle(.iconOnly)
      }
      .menuIndicator(.hidden)
      .menuStyle(.button)
      .buttonStyle(.borderless)
      .fixedSize()
      .help("Actions")
      .disabled(items.isEmpty)
    case .toolbar:
      ForEach(items) { item in
        if item.children.isEmpty {
          Button(role: item.role, action: item.action) {
            Label(item.title, systemImage: item.systemImage)
          }
          .disabled(item.isDisabled)
          .help(item.help ?? item.title)
        } else {
          Menu {
            ObjectMenuButtons(items: item.children)
          } label: {
            Label(item.title, systemImage: item.systemImage)
          }
          .help(item.title)
        }
      }
    }
  }
}

/// The actions of an object as plain buttons, for `contextMenu`.
public struct ObjectMenuButtons: View {
  let items: [ObjectMenuItem]

  public init(items: [ObjectMenuItem]) {
    self.items = items
  }

  public var body: some View {
    ForEach(items) { item in
      if item.children.isEmpty {
        Button(role: item.role, action: item.action) {
          Label(item.title, systemImage: item.systemImage)
        }
        .disabled(item.isDisabled)
        .help(item.help ?? "")
      } else {
        Menu {
          ObjectMenuButtons(items: item.children)
        } label: {
          Label(item.title, systemImage: item.systemImage)
        }
      }
    }
  }
}

#Preview("Object menu") {
  @Previewable @State var confirm = ConfirmPresenter()
  let pod = DeletableObject(kind: "Pod", namespace: "default", name: "nginx-7c5d", podPhase: "Running")
  let items = ObjectMenuItems.standard(
    for: pod, clusterName: "kind-dev", isEditable: true, isRemovable: true, confirm: confirm,
    extraItems: [ObjectMenuItem(id: "logs", title: "Logs", systemImage: "text.alignleft", action: {})],
    onEdit: {}, onDelete: { _ in })
  HStack(spacing: 24) {
    ObjectMenu(items: items)
    HStack { ObjectMenu(items: items, style: .toolbar) }
  }
  .padding()
  .confirmDialog(confirm)
}
