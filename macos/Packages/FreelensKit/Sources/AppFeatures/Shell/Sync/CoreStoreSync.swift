/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation
import SidecarClient

/// Keeps a copy of a core store of the Electron main process, such as `lens-hotbar-store`, as a
/// frame of the Electron app does (`create-core.injectable.ts` of the renderer):
///
/// 1. It listens on the sync channel before it asks, so that no change main sends after the
///    question passes unseen.
/// 2. It asks main for the state.
/// 3. It applies the last change that arrived while it waited, if one did, and the answer
///    otherwise.
/// 4. Only then does `send` pass the changes of the app to main.
public actor CoreStoreSync {
  public enum SyncError: Error, Equatable, CustomStringConvertible {
    case refused(configName: String, reason: String)
    case badAnswer(configName: String)

    public var description: String {
      switch self {
      case .refused(let name, let reason): "Main did not send the state of \(name): \(reason)"
      case .badAnswer(let name): "Main sent an answer for \(name) that is not a state"
      }
    }
  }

  public let configName: String
  private let messaging: any ShellMessaging
  private let apply: @MainActor @Sendable (JSONValue) -> Void
  private var isLoaded = false
  private var listenTask: Task<Void, Never>?
  private var lastSent: JSONValue?
  private var lastReceived: JSONValue?
  /// The last change that arrived before the answer.
  private var pendingModel: JSONValue?

  /// `apply` gets each state of main: first the loaded one, then every change.
  public init(
    configName: String, messaging: any ShellMessaging, apply: @escaping @MainActor @Sendable (JSONValue) -> Void
  ) {
    self.configName = configName
    self.messaging = messaging
    self.apply = apply
  }

  /// Loads the state and starts to follow the changes of main.
  public func start() async throws {
    stop()
    let stream = try await messaging.messages(on: ShellChannels.coreStoreFromMain(configName))
    pendingModel = nil
    listenTask = Task { [weak self] in
      do {
        for try await model in stream {
          guard let self else { return }
          await self.received(model)
        }
      } catch {}
    }

    let answer = try await messaging.request(ShellChannels.coreStoreState, payload: .string(configName))
    guard answer["callWasSuccessful"] == .bool(true) else {
      stop()
      throw SyncError.refused(configName: configName, reason: answer["error"]?.stringValue ?? "unknown error")
    }
    guard let response = answer["response"] else {
      stop()
      throw SyncError.badAnswer(configName: configName)
    }
    let model = pendingModel ?? response
    pendingModel = nil
    isLoaded = true
    lastReceived = model
    await apply(model)
  }

  public func stop() {
    listenTask?.cancel()
    listenTask = nil
    isLoaded = false
  }

  /// Sends the state of the app to main, after the load, unless it is the state main sent last or
  /// the one sent last.
  public func send(_ model: JSONValue) async throws {
    guard isLoaded, model != lastReceived, model != lastSent else { return }
    lastSent = model
    // Main holds the state sent now, so the state it sent before no longer counts: a change that
    // goes back to it still has to reach main.
    lastReceived = nil
    try await messaging.send(message: ShellChannels.coreStoreToMain(configName), payload: model)
  }

  private func received(_ model: JSONValue) async {
    guard isLoaded else {
      pendingModel = model
      return
    }
    lastReceived = model
    lastSent = nil
    await apply(model)
  }
}
