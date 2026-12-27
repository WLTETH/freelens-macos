/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation
import Observation
import SwiftUI

/// A question that asks the user to confirm an action.
public struct ConfirmRequest: Identifiable {
  public let id = UUID()
  public var message: AttributedString
  public var labelOk: String
  public var labelCancel: String
  /// `.destructive` for an action that deletes or removes something.
  public var okRole: ButtonRole?
  public var ok: @MainActor () async throws -> Void
  public var cancel: @MainActor () async throws -> Void

  public init(
    message: AttributedString, labelOk: String = "Ok", labelCancel: String = "Cancel", okRole: ButtonRole? = nil,
    ok: @escaping @MainActor () async throws -> Void = {},
    cancel: @escaping @MainActor () async throws -> Void = {}
  ) {
    self.message = message
    self.labelOk = labelOk
    self.labelCancel = labelCancel
    self.okRole = okRole
    self.ok = ok
    self.cancel = cancel
  }

  public init(
    message: String, labelOk: String = "Ok", labelCancel: String = "Cancel", okRole: ButtonRole? = nil,
    ok: @escaping @MainActor () async throws -> Void = {},
    cancel: @escaping @MainActor () async throws -> Void = {}
  ) {
    self.init(
      message: AttributedString(message), labelOk: labelOk, labelCancel: labelCancel, okRole: okRole, ok: ok,
      cancel: cancel)
  }
}

/// Shows one confirmation at a time.
///
/// The dialog stays open while the confirmed action runs, with a progress indicator in its
/// confirm button, and closes when the action ends. When the action or the cancel action fails,
/// the error shows as a notification.
@MainActor
@Observable
public final class ConfirmPresenter {
  public private(set) var request: ConfirmRequest?
  public private(set) var isSaving = false

  @ObservationIgnored private let notifications: NotificationStore?

  public init(notifications: NotificationStore? = nil) {
    self.notifications = notifications
  }

  public func open(_ request: ConfirmRequest) {
    self.request = request
  }

  /// Asks, and returns `true` when the user confirms.
  public func confirm(
    message: AttributedString, labelOk: String = "Ok", labelCancel: String = "Cancel", okRole: ButtonRole? = nil
  ) async -> Bool {
    await withCheckedContinuation { continuation in
      open(
        ConfirmRequest(
          message: message, labelOk: labelOk, labelCancel: labelCancel, okRole: okRole,
          ok: { continuation.resume(returning: true) },
          cancel: { continuation.resume(returning: false) }))
    }
  }

  /// Wraps an action so that it runs only after the user confirms it.
  public func withConfirmation(_ request: ConfirmRequest) -> @MainActor () -> Void {
    { [weak self] in self?.open(request) }
  }

  public func confirmRequest() async {
    guard let request else {
      return
    }
    isSaving = true
    do {
      try await request.ok()
    } catch {
      notifications?.showError("Confirmation action failed:\n\(Self.describe(error))")
    }
    finish(request)
  }

  public func cancelRequest() async {
    guard let request else {
      return
    }
    do {
      try await request.cancel()
    } catch {
      notifications?.showError("Cancelling action failed:\n\(Self.describe(error))")
    }
    finish(request)
  }

  private func finish(_ finished: ConfirmRequest) {
    isSaving = false
    if request?.id == finished.id {
      request = nil
    }
  }

  static func describe(_ error: any Error) -> String {
    if let localized = error as? LocalizedError, let description = localized.errorDescription {
      return description
    }
    return String(describing: error)
  }
}
