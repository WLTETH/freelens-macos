/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import SwiftUI

/// The notifications, stacked at the top right of the window above the content.
///
/// Each notification floats on glass, because it sits on the controls layer over the content. Its
/// icon and a light tint carry its status. VoiceOver reads a new notification when it shows.
public struct NotificationsOverlay: View {
  let store: NotificationStore

  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  public init(store: NotificationStore) {
    self.store = store
  }

  public var body: some View {
    GeometryReader { proxy in
      let width = min(max(350, proxy.size.width * 0.35), proxy.size.width - 32)
      ViewThatFits(in: .vertical) {
        stack(width: width)
        ScrollView {
          stack(width: width)
        }
        .defaultScrollAnchor(.bottom)
        .scrollIndicators(.never)
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
    }
    .animation(reduceMotion ? .none : .snappy, value: store.notifications.map(\.id))
  }

  private func stack(width: CGFloat) -> some View {
    // The container spacing is below the gap between cards, so the cards do not merge.
    GlassEffectContainer(spacing: 8) {
      VStack(alignment: .trailing, spacing: 16) {
        ForEach(store.notifications) { notification in
          NotificationCard(notification: notification, store: store)
            .frame(width: width)
            .transition(reduceMotion ? .opacity : .move(edge: .trailing).combined(with: .opacity))
        }
      }
      .padding(16)
    }
  }
}

struct NotificationCard: View {
  let notification: AppNotification
  let store: NotificationStore

  var body: some View {
    HStack(alignment: .firstTextBaseline, spacing: 8) {
      Image(systemName: notification.status.systemImage)
        .foregroundStyle(notification.status.tone.fill)
        .imageScale(.large)
        .accessibilityHidden(true)
      VStack(alignment: .leading, spacing: 8) {
        if let title = notification.title {
          Text(title).bold()
        }
        Text(notification.message)
          .fixedSize(horizontal: false, vertical: true)
          .textSelection(.enabled)
        if !notification.actions.isEmpty {
          HStack(spacing: 8) {
            ForEach(notification.actions) { action in
              Button(action.title) { store.run(action, of: notification.id) }
                .buttonStyle(.bordered)
            }
          }
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      Button {
        store.close(id: notification.id)
      } label: {
        Image(systemName: "xmark")
      }
      .buttonStyle(.borderless)
      .help("Close")
      .accessibilityLabel("Close")
    }
    .padding(12)
    .glassEffect(.regular.tint(notification.status.tone.fill.opacity(0.18)), in: .rect(cornerRadius: 12))
    .onHover { isOver in
      if isOver {
        store.pauseTimer(id: notification.id)
      } else {
        store.resumeTimer(id: notification.id)
      }
    }
    .accessibilityElement(children: .contain)
    .accessibilityLabel("\(notification.status.spokenName): \(notification.spokenText)")
    .onAppear {
      AccessibilityNotification.Announcement("\(notification.status.spokenName): \(notification.spokenText)").post()
    }
  }
}

extension View {
  /// Shows the notifications of the store over this view.
  public func notificationsOverlay(_ store: NotificationStore) -> some View {
    overlay { NotificationsOverlay(store: store) }
  }
}

#Preview("Notifications") {
  @Previewable @State var store: NotificationStore = {
    let store = NotificationStore()
    store.showSuccess(
      "You can manage your port forwards on the Port Forwarding Page.", title: "Port Forwarding", timeout: nil,
      actions: [NotificationAction("Go to Port Forwarding") {}])
    store.showInfo("A new version of Freelens is available.")
    store.showError("Confirmation action failed:\npods \"nginx-7c5d\" is forbidden: User cannot delete resource")
    return store
  }()
  Color(nsColor: .textBackgroundColor)
    .frame(width: 900, height: 420)
    .notificationsOverlay(store)
}
