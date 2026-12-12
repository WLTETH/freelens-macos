/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation
import Observation

/// What a notification reports, which decides its color and icon.
public enum NotificationStatus: String, Sendable {
  case ok
  case error
  case info

  public var tone: StatusTone {
    switch self {
    case .ok: .ok
    case .error: .error
    case .info: .info
    }
  }

  public var systemImage: String {
    switch self {
    case .ok: "checkmark.circle.fill"
    case .error: "exclamationmark.octagon.fill"
    case .info: "info.circle.fill"
    }
  }

  /// The word VoiceOver reads before the message.
  public var spokenName: String {
    switch self {
    case .ok: "Success"
    case .error: "Error"
    case .info: "Information"
    }
  }
}

/// A button in a notification, such as "Go to Port Forwarding". The notification closes after the
/// action runs.
public struct NotificationAction: Identifiable {
  public var id: String { title }
  public var title: String
  public var action: @MainActor () -> Void

  public init(_ title: String, action: @escaping @MainActor () -> Void) {
    self.title = title
    self.action = action
  }
}

/// Text a notification shows: a `String`, or an `AttributedString` with bold parts or links.
public protocol NotificationText {
  var attributed: AttributedString { get }
}

extension String: NotificationText {
  public var attributed: AttributedString { AttributedString(self) }
}

extension AttributedString: NotificationText {
  public var attributed: AttributedString { self }
}

public struct AppNotification: Identifiable {
  public let id: String
  /// A bold first line, such as "Port Forwarding".
  public var title: String?
  public var message: AttributedString
  public var status: NotificationStatus
  /// How long the notification shows before it hides by itself. `nil` keeps it until closed.
  public var timeout: Duration?
  public var actions: [NotificationAction]

  /// The title and the message as one text, for VoiceOver and tests.
  public var spokenText: String {
    [title, String(message.characters)].compactMap { $0 }.joined(separator: "\n")
  }
}

/// The notifications that show over the window, newest last.
///
/// A notification with the id of one that shows replaces it in place. A timeout starts when the
/// notification shows, stops while the pointer is over it, and starts again when the pointer
/// leaves.
@MainActor
@Observable
public final class NotificationStore {
  public private(set) var notifications: [AppNotification] = []

  @ObservationIgnored private var timers: [String: Task<Void, Never>] = [:]
  @ObservationIgnored private var closeHandlers: [String: @MainActor () -> Void] = [:]
  @ObservationIgnored private var nextId = 0
  @ObservationIgnored private let clock: any Clock<Duration>

  public init(clock: any Clock<Duration> = ContinuousClock()) {
    self.clock = clock
  }

  /// Shows a notification and returns an action that removes it.
  @discardableResult
  public func show(
    _ message: some NotificationText, title: String? = nil, status: NotificationStatus, timeout: Duration? = nil,
    id: String? = nil, actions: [NotificationAction] = [], onClose: (@MainActor () -> Void)? = nil
  ) -> @MainActor () -> Void {
    let id = id ?? nextGeneratedId()
    let notification = AppNotification(
      id: id, title: title, message: message.attributed, status: status, timeout: timeout, actions: actions)
    if let index = notifications.firstIndex(where: { $0.id == id }) {
      notifications[index] = notification
    } else {
      notifications.append(notification)
    }
    closeHandlers[id] = onClose
    startTimer(id: id)
    return { [weak self] in self?.remove(id: id) }
  }

  /// Shows an error until the user closes it.
  @discardableResult
  public func showError(
    _ message: some NotificationText, title: String? = nil, timeout: Duration? = nil, id: String? = nil,
    actions: [NotificationAction] = []
  ) -> @MainActor () -> Void {
    show(message, title: title, status: .error, timeout: timeout, id: id, actions: actions)
  }

  /// Shows a success message for five seconds.
  @discardableResult
  public func showSuccess(
    _ message: some NotificationText, title: String? = nil, timeout: Duration? = .seconds(5), id: String? = nil,
    actions: [NotificationAction] = []
  ) -> @MainActor () -> Void {
    show(message, title: title, status: .ok, timeout: timeout, id: id, actions: actions)
  }

  /// Shows information until the user closes it.
  @discardableResult
  public func showInfo(
    _ message: some NotificationText, title: String? = nil, timeout: Duration? = nil, id: String? = nil,
    actions: [NotificationAction] = []
  ) -> @MainActor () -> Void {
    show(message, title: title, status: .info, timeout: timeout, id: id, actions: actions)
  }

  /// Shows information for five seconds.
  @discardableResult
  public func showShortInfo(
    _ message: some NotificationText, title: String? = nil, timeout: Duration? = .seconds(5), id: String? = nil,
    actions: [NotificationAction] = []
  ) -> @MainActor () -> Void {
    show(message, title: title, status: .info, timeout: timeout, id: id, actions: actions)
  }

  /// Runs an action of a notification, then removes the notification.
  public func run(_ action: NotificationAction, of id: String) {
    action.action()
    remove(id: id)
  }

  /// Removes a notification that timed out or that the code removes.
  public func remove(id: String) {
    stopTimer(id: id)
    closeHandlers[id] = nil
    notifications.removeAll { $0.id == id }
  }

  /// Removes a notification the user closed, and runs its close action.
  public func close(id: String) {
    let handler = closeHandlers[id]
    remove(id: id)
    handler?()
  }

  /// Stops the timeout while the pointer is over the notification.
  public func pauseTimer(id: String) {
    stopTimer(id: id)
  }

  /// Starts the timeout again when the pointer leaves the notification.
  public func resumeTimer(id: String) {
    startTimer(id: id)
  }

  private func nextGeneratedId() -> String {
    nextId += 1
    return "notification_\(nextId)"
  }

  private func startTimer(id: String) {
    stopTimer(id: id)
    guard let timeout = notifications.first(where: { $0.id == id })?.timeout, timeout > .zero else {
      return
    }
    let clock = clock
    timers[id] = Task { [weak self] in
      do {
        try await clock.sleep(for: timeout)
      } catch {
        return
      }
      self?.remove(id: id)
    }
  }

  private func stopTimer(id: String) {
    timers.removeValue(forKey: id)?.cancel()
  }
}
