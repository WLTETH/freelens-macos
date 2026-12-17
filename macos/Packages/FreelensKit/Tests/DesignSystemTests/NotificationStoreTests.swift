/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation
import Synchronization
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
    let clock = ManualClock()
    let store = NotificationStore(clock: clock)
    var closed = 0
    store.show("a", status: .info, id: "a", onClose: { closed += 1 })
    store.show("b", status: .info, timeout: .milliseconds(20), id: "b", onClose: { closed += 1 })
    store.close(id: "a")
    #expect(closed == 1)
    #expect(await settle { clock.sleepers == 1 })
    clock.advance(by: .milliseconds(20))
    #expect(await settle { store.notifications.isEmpty })
    #expect(closed == 1)
  }

  @Test func pauseKeepsTheNotificationAndResumeStartsTheTimeoutAgain() async {
    let clock = ManualClock()
    let store = NotificationStore(clock: clock)
    store.showSuccess("saved", timeout: .milliseconds(50), id: "s")
    #expect(await settle { clock.sleepers == 1 })
    store.pauseTimer(id: "s")
    #expect(await settle { clock.sleepers == 0 })
    clock.advance(by: .milliseconds(200))
    // Give a timer that should not exist the turns to fire.
    _ = await settle { false }
    #expect(store.notifications.count == 1)
    store.resumeTimer(id: "s")
    #expect(await settle { clock.sleepers == 1 })
    clock.advance(by: .milliseconds(49))
    #expect(store.notifications.count == 1)
    clock.advance(by: .milliseconds(1))
    #expect(await settle { store.notifications.isEmpty })
  }

  /// Lets the timer tasks run until `condition` holds. It counts turns, not time, so a busy main
  /// actor cannot make it fail.
  func settle(_ condition: () -> Bool) async -> Bool {
    for _ in 0..<1_000 {
      if condition() {
        return true
      }
      await Task.yield()
    }
    return condition()
  }
}

/// A clock that moves only when a test advances it.
final class ManualClock: Clock, Sendable {
  struct Instant: InstantProtocol {
    var offset: Duration

    func advanced(by duration: Duration) -> Instant {
      Instant(offset: offset + duration)
    }

    func duration(to other: Instant) -> Duration {
      other.offset - offset
    }

    static func < (lhs: Instant, rhs: Instant) -> Bool {
      lhs.offset < rhs.offset
    }
  }

  private struct Sleeper {
    let id: Int
    let deadline: Instant
    let continuation: CheckedContinuation<Void, any Error>
  }

  private struct State {
    var now = Instant(offset: .zero)
    var nextId = 0
    var sleepers: [Sleeper] = []
  }

  private let state = Mutex(State())

  var now: Instant { state.withLock { $0.now } }
  var minimumResolution: Duration { .zero }

  /// How many tasks sleep on the clock.
  var sleepers: Int { state.withLock { $0.sleepers.count } }

  func sleep(until deadline: Instant, tolerance: Duration?) async throws {
    let id = state.withLock { state in
      state.nextId += 1
      return state.nextId
    }
    try await withTaskCancellationHandler {
      try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
        enum Outcome { case wait, wake, cancel }
        let outcome = state.withLock { state -> Outcome in
          if Task.isCancelled { return .cancel }
          if deadline <= state.now { return .wake }
          state.sleepers.append(Sleeper(id: id, deadline: deadline, continuation: continuation))
          return .wait
        }
        switch outcome {
        case .wait: break
        case .wake: continuation.resume()
        case .cancel: continuation.resume(throwing: CancellationError())
        }
      }
    } onCancel: {
      let sleeper = state.withLock { state in
        state.sleepers.firstIndex { $0.id == id }.map { state.sleepers.remove(at: $0) }
      }
      sleeper?.continuation.resume(throwing: CancellationError())
    }
  }

  /// Moves the clock on and wakes the tasks whose deadline it reaches.
  func advance(by duration: Duration) {
    let woken = state.withLock { state in
      state.now = state.now.advanced(by: duration)
      let now = state.now
      let woken = state.sleepers.filter { $0.deadline <= now }
      state.sleepers.removeAll { $0.deadline <= now }
      return woken
    }
    for sleeper in woken {
      sleeper.continuation.resume()
    }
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
