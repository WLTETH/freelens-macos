/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation

/// The values of a release or a chart in an editor, in one of three states. There is no text outside
/// the `loaded` state, so an action that needs the values (a save, an upgrade, an install) cannot run
/// with empty ones because a request failed or has not answered yet. A user who clears the text of a
/// loaded state on purpose still has the `loaded` state, with an empty text.
public enum HelmValuesState: Equatable, Sendable {
  case loading
  /// `source` names what `text` was loaded for, such as the chart and version, or the release and
  /// whether it was the user-supplied values only. An action runs only when it still matches.
  case loaded(source: String, text: String)
  case failed(String)

  /// The text of the editor. Empty outside the `loaded` state.
  public var text: String {
    if case .loaded(_, let text) = self { text } else { "" }
  }

  public var isLoaded: Bool {
    if case .loaded = self { true } else { false }
  }

  public var isLoading: Bool { self == .loading }

  /// The text of the failure, with its cause.
  public var error: String? {
    if case .failed(let message) = self { message } else { nil }
  }

  /// The source and the text of a loaded state: what an action takes before its first `await`.
  public var snapshot: (source: String, text: String)? {
    if case .loaded(let source, let text) = self { (source, text) } else { nil }
  }

  /// Sets the text the user typed. Typing in a state that is not loaded changes nothing.
  mutating func edit(_ text: String) {
    if case .loaded(let source, _) = self { self = .loaded(source: source, text: text) }
  }

  @MainActor static func failure(_ error: Error) -> HelmValuesState {
    .failed("Failed to load the values: \(HelmChartsModel.describe(error))")
  }
}
