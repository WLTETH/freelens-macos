/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation
import Testing

@testable import DesignSystem

@MainActor @Suite struct NotificationStoreTests {
  @Test func showsNewestLast() {
    let store = NotificationStore()
    store.showInfo("first")
    store.showError("second")
    #expect(store.notifications.map(\.spokenText) == ["first", "second"])
    #expect(store.notifications.map(\.status) == [.info, .error])
  }

  @Test func replacesNotificationWithSameId() {
    let store = NotificationStore()
    store.showInfo("first", id: "update")
    store.showError("other")
    store.showSuccess("second", id: "update")
    #expect(store.notifications.map(\.spokenText) == ["second", "other"])
  }

  @Test func showsTitleRichMessageAndActions() throws {
    let store = NotificationStore()
    var message = AttributedString("Go to ")
    var bold = AttributedString("Settings")
    bold.inlinePresentationIntent = .stronglyEmphasized
    message += bold
    var navigated = 0
    store.showSuccess(
      message, title: "Port Forwarding", id: "pf",
      actions: [NotificationAction("Go to Port Forwarding") { navigated += 1 }])
    let shown = try #require(store.notifications.first)
    #expect(shown.title == "Port Forwarding")
    #expect(shown.message == message)
    #expect(shown.spokenText == "Port Forwarding\nGo to Settings")
    #expect(shown.actions.map(\.title) == ["Go to Port Forwarding"])
    store.run(shown.actions[0], of: shown.id)
    #expect(navigated == 1)
    #expect(store.notifications.isEmpty)
  }

  @Test func usesTheTimeoutsOfTheElectronApp() {
    let store = NotificationStore()
    store.showError("e")
    store.showInfo("i")
    store.showSuccess("s")
    store.showShortInfo("si")
    #expect(store.notifications.map(\.timeout) == [nil, nil, .seconds(5), .seconds(5)])
  }

  @Test func returnedActionRemovesTheNotification() {
    let store = NotificationStore()
    let dismiss = store.showError("e")
    dismiss()
    #expect(store.notifications.isEmpty)
  }

  @Test func closeRunsTheCloseActionButTimeoutDoesNot() async {
    let store = NotificationStore()
    var closed = 0
    store.show("a", status: .info, id: "a", onClose: { closed += 1 })
    store.show("b", status: .info, timeout: .milliseconds(20), id: "b", onClose: { closed += 1 })
    store.close(id: "a")
    #expect(closed == 1)
    #expect(await waitUntil { store.notifications.isEmpty })
    #expect(closed == 1)
  }

  @Test func pauseKeepsTheNotificationAndResumeStartsTheTimeoutAgain() async throws {
    let store = NotificationStore()
    store.showSuccess("saved", timeout: .milliseconds(50), id: "s")
    store.pauseTimer(id: "s")
    try await Task.sleep(for: .milliseconds(200))
    #expect(store.notifications.count == 1)
    store.resumeTimer(id: "s")
    #expect(await waitUntil { store.notifications.isEmpty })
  }

  /// Waits for a timeout to fire. The deadline is long because other tests may hold the main actor.
  func waitUntil(_ condition: () -> Bool) async -> Bool {
    let deadline = ContinuousClock.now + .seconds(10)
    while !condition() {
      if ContinuousClock.now > deadline {
        return false
      }
      try? await Task.sleep(for: .milliseconds(20))
    }
    return true
  }
}

@MainActor @Suite struct ConfirmPresenterTests {
  struct Failure: Error, CustomStringConvertible {
    var description: String { "forbidden" }
  }

  @Test func confirmReturnsTrueAndCancelFalse() async {
    let presenter = ConfirmPresenter()
    async let confirmed = presenter.confirm(message: "Sure?")
    await Task.yield()
    while presenter.request == nil { await Task.yield() }
    await presenter.confirmRequest()
    #expect(await confirmed)

    async let cancelled = presenter.confirm(message: "Sure?")
    while presenter.request == nil { await Task.yield() }
    await presenter.cancelRequest()
    #expect(await cancelled == false)
  }

  @Test func showsFailedActionAsErrorNotification() async {
    let notifications = NotificationStore()
    let presenter = ConfirmPresenter(notifications: notifications)
    presenter.open(ConfirmRequest(message: "Sure?", ok: { throw Failure() }))
    await presenter.confirmRequest()
    #expect(presenter.request == nil)
    #expect(presenter.isSaving == false)
    #expect(notifications.notifications.map(\.spokenText) == ["Confirmation action failed:\nforbidden"])
    #expect(notifications.notifications.first?.status == .error)
  }

  @Test func showsFailedCancelAsErrorNotification() async {
    let notifications = NotificationStore()
    let presenter = ConfirmPresenter(notifications: notifications)
    presenter.open(ConfirmRequest(message: "Sure?", cancel: { throw Failure() }))
    await presenter.cancelRequest()
    #expect(notifications.notifications.map(\.spokenText) == ["Cancelling action failed:\nforbidden"])
  }

  @Test func staysOpenAndSavingWhileTheActionRuns() async {
    let presenter = ConfirmPresenter()
    var observed: (Bool, Bool)?
    presenter.open(
      ConfirmRequest(message: "Sure?", labelOk: "Remove", ok: { observed = (presenter.isSaving, presenter.request != nil) }))
    await presenter.confirmRequest()
    #expect(observed?.0 == true)
    #expect(observed?.1 == true)
    #expect(presenter.request == nil)
  }

  @Test func usesTheDefaultLabels() {
    let request = ConfirmRequest(message: "Sure?")
    #expect(request.labelOk == "Ok")
    #expect(request.labelCancel == "Cancel")
  }
}
