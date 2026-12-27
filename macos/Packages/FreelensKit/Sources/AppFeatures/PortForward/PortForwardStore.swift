/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation
import Observation
import os

/// The port forwards of one cluster (`PortForwardStore`): the list the page shows, and the calls that
/// start, stop, change and remove a forward in the sidecar.
///
/// The forwards are saved after every change, so that they come back with the cluster. The Electron
/// app saves them only while the Port Forwarding page shows, which loses a forward that was never
/// seen there.
@MainActor
@Observable
final class PortForwardStore {
  /// The forwards, in the order they were added.
  private(set) var forwards: [ForwardedPort] = []
  /// Grows with every change of the list or of a forward, for the views that check the state of a port.
  private(set) var revision = 0
  /// Whether the saved forwards were read and the active ones were started.
  private(set) var isReady = false

  @ObservationIgnored private let backend: any PortForwardBackend
  @ObservationIgnored private let persistence: any PortForwardPersistence
  /// Shows the error notification of the page ("Port Forwarding", with a button to the page).
  @ObservationIgnored private let notifyError: @MainActor (String) -> Void
  @ObservationIgnored private var readiness: Task<Void, Never>?
  @ObservationIgnored private var saving: Task<Void, Never>?

  private static let logger = Logger(subsystem: "app.freelens", category: "PortForwardStore")

  init(
    backend: any PortForwardBackend, persistence: any PortForwardPersistence,
    notifyError: @escaping @MainActor (String) -> Void
  ) {
    self.backend = backend
    self.persistence = persistence
    self.notifyError = notifyError
  }

  // MARK: Loading

  /// Reads the saved forwards and starts them: the disabled ones are added first, then the active
  /// ones, which start together. Runs once; later calls wait for the first.
  func load() async {
    if let readiness {
      await readiness.value
      return
    }
    let task = Task { @MainActor [self] in
      await restore()
      isReady = true
    }
    readiness = task
    await task.value
  }

  /// The ids of the forwards that did not start at launch. They stay active in the saved list until
  /// the user starts, stops, changes or removes them.
  private var retryAtLaunch: Set<String> = []

  private func restore() async {
    guard let saved = await persistence.load(), !saved.isEmpty else { return }
    Self.logger.info("starting saved port-forwards")
    for forward in saved where forward.status == .disabled { _ = await add(forward) }
    // An entry without a status is active (older versions of the app saved none).
    let starting = saved.filter { $0.status == .active }.map { forward in Task { @MainActor in await self.add(forward) } }
    var results: [ForwardedPort] = []
    for task in starting { results.append(await task.value) }
    let failed = results.filter { $0.status == .disabled }
    if !failed.isEmpty {
      // Saved as active still, so that the next launch tries them again, as the Electron app does.
      retryAtLaunch.formUnion(failed.map(\.id))
      changed()
      notifyError("One or more port-forwards could not be started")
    }
  }

  // MARK: Lookup

  func find(_ forward: ForwardedPort) -> ForwardedPort? {
    forwards.first { $0.isSame(as: forward) }
  }

  func forward(withId id: String) -> ForwardedPort? {
    forwards.first { $0.id == id }
  }

  // MARK: Changes

  /// Adds a forward and starts it unless its status is disabled. A forward that exists is returned as
  /// it is. A local port of 0 takes any free port. The answer is the forward with the status it
  /// reached (disabled when it did not start) and its local port.
  @discardableResult
  func add(_ forward: ForwardedPort) async -> ForwardedPort {
    if let existing = find(forward) { return existing }
    forwards.append(forward)
    changed()
    guard forward.status == .active else { return forward }
    return (try? await start(forward)) ?? forward
  }

  /// Changes the local port, the protocol and the address of a forward. One that runs is stopped and
  /// started again with the new values; a stopped one only takes them.
  ///
  /// - Throws: when the forward is not in the list.
  func modify(_ forward: ForwardedPort, desiredPort: Int) async throws -> ForwardedPort {
    guard var current = find(forward) else { throw PortForwardError.notFound }
    retryAtLaunch.remove(current.id)
    let wasActive = current.status == .active
    if wasActive {
      // Assume it stopped when this fails, and start it again.
      try? await stop(current)
      guard let stopped = find(forward) else { throw PortForwardError.notFound }
      current = stopped
    }
    current.forwardPort = desiredPort
    current.protocolName = forward.protocolName
    current.address = forward.address
    replace(current)
    return wasActive ? try await start(current) : current
  }

  /// The result of `remove`.
  struct Removal: Equatable {
    /// Whether a forward that ran could not be stopped, so that it may still run.
    var stopFailed = false
  }

  /// Stops a forward and takes it off the list. The forward leaves the list also when the stop
  /// fails.
  @discardableResult
  func remove(_ forward: ForwardedPort) async -> Removal {
    guard let current = find(forward) else {
      Self.logger.warning("Error getting port-forward: port-forward not found")
      return Removal()
    }
    retryAtLaunch.remove(current.id)
    var removal = Removal()
    do {
      try await stop(forward)
    } catch {
      if current.status == .active {
        removal.stopFailed = true
        Self.logger.warning("Error removing port-forward: \(String(describing: error), privacy: .public)")
      }
    }
    forwards.removeAll { $0.isSame(as: forward) }
    changed()
    return removal
  }

  func removeAll(_ items: [ForwardedPort]) async -> [Removal] {
    let removing = items.map { item in Task { @MainActor in await self.remove(item) } }
    var removals: [Removal] = []
    for task in removing { removals.append(await task.value) }
    return removals
  }

  /// Stops a forward and marks it disabled. A forward that is not in the list is left alone.
  ///
  /// - Throws: when the sidecar could not stop it; its status is unchanged then.
  func stop(_ forward: ForwardedPort) async throws {
    guard var current = find(forward) else {
      Self.logger.warning("Error getting port-forward: port-forward not found")
      return
    }
    retryAtLaunch.remove(current.id)
    do {
      try await backend.stop(forward)
    } catch {
      Self.logger.warning("Error stopping active port-forward: \(String(describing: error), privacy: .public)")
      throw error
    }
    // The list may have changed while the sidecar answered.
    current = find(forward) ?? current
    current.status = .disabled
    replace(current)
  }

  /// Starts a forward of the list, on its local port, or on any free one when that is 0. The answer
  /// is the forward with the status it reached: disabled when it did not start.
  ///
  /// - Throws: when the forward is not in the list.
  @discardableResult
  func start(_ forward: ForwardedPort) async throws -> ForwardedPort {
    guard var current = find(forward) else { throw PortForwardError.notFound }
    retryAtLaunch.remove(current.id)
    do {
      let port = try await backend.start(current)
      if current.forwardPort != 0, port != current.forwardPort {
        Self.logger.warning("specified \(current.forwardPort), got \(port)")
      }
      current.forwardPort = port
      current.status = .active
    } catch {
      Self.logger.warning("Error starting port-forward: \(String(describing: error), privacy: .public)")
      current.status = .disabled
    }
    replace(current)
    return current
  }

  /// The forward as the sidecar has it: active with its local port when it runs, disabled when it
  /// does not. `nil` when the sidecar does not answer.
  ///
  /// - Throws: when the forward is not in the list.
  func currentState(of forward: ForwardedPort) async throws -> ForwardedPort? {
    guard let current = find(forward) else { throw PortForwardError.notFound }
    do {
      let port = try await backend.activePort(of: forward)
      var state = current
      state.status = port != nil ? .active : .disabled
      state.forwardPort = port ?? 0
      return state
    } catch {
      Self.logger.warning("Error getting active port-forward: \(String(describing: error), privacy: .public)")
      return nil
    }
  }

  // MARK: Saving

  private func replace(_ forward: ForwardedPort) {
    guard let index = forwards.firstIndex(where: { $0.isSame(as: forward) }) else { return }
    forwards[index] = forward
    changed()
  }

  private func changed() {
    revision += 1
    let snapshot = forwards.map { forward in
      var saved = forward
      if retryAtLaunch.contains(forward.id) { saved.status = .active }
      return saved
    }
    let previous = saving
    let persistence = persistence
    // One save after the other, so that the last list is the one the file ends with.
    saving = Task {
      await previous?.value
      await persistence.save(snapshot)
    }
  }

  /// Waits until the saves started so far are done, for tests and for a quit.
  func flush() async {
    await saving?.value
  }
}
