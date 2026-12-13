/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation
import Observation
import SidecarClient
import os

/// The state of one core store of main, such as `lens-weblink-store`, that a feature reads and
/// changes. It loads each time the shell connects, and sends every change to main.
@MainActor
@Observable
public final class SyncedCoreStore {
  public let configName: String
  /// The state main sent last, or the state after the last change. `nil` until it loads.
  public private(set) var state: JSONValue?

  @ObservationIgnored private var sync: CoreStoreSync?
  private static let logger = Logger(subsystem: "app.freelens", category: "CoreStore")

  public init(configName: String) {
    self.configName = configName
  }

  /// Loads the state and follows its changes, until the next connection.
  public func connect(to messaging: any ShellMessaging) async {
    if let sync { await sync.stop() }
    let sync = CoreStoreSync(configName: configName, messaging: messaging) { [weak self] model in
      self?.state = model
    }
    self.sync = sync
    do {
      try await sync.start()
    } catch {
      Self.logger.error(
        "Could not load \(self.configName, privacy: .public): \(String(describing: error), privacy: .public)")
    }
  }

  /// Changes the state and sends it to main. Does nothing until the state is loaded.
  public func update(_ change: (inout JSONValue) -> Void) {
    guard var next = state else { return }
    change(&next)
    guard next != state else { return }
    state = next
    guard let sync else { return }
    Task {
      do {
        try await sync.send(next)
      } catch {
        Self.logger.error(
          "Could not send \(self.configName, privacy: .public): \(String(describing: error), privacy: .public)")
      }
    }
  }

  /// Sets the state as if main had sent it, for previews and tests.
  public func setState(_ state: JSONValue?) {
    self.state = state
  }
}

extension JSONValue {
  /// The members of an object, or `nil` for any other value.
  var objectValue: [String: JSONValue]? {
    if case .object(let members) = self { return members }
    return nil
  }

  /// The elements of an array, or `nil` for any other value.
  var arrayValue: [JSONValue]? {
    if case .array(let elements) = self { return elements }
    return nil
  }

  var boolValue: Bool? {
    if case .bool(let value) = self { return value }
    return nil
  }

  /// Sets a member of an object. Any other value becomes an object first.
  mutating func set(_ key: String, to value: JSONValue?) {
    var members = objectValue ?? [:]
    members[key] = value
    self = .object(members)
  }
}
