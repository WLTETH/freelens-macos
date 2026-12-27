/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import SwiftUI

/// The state a status brick shows, such as the state of one container of a pod.
public enum BrickState: String, CaseIterable, Sendable {
  case running
  case pending
  case restarted
  case evicted
  case waiting
  case succeeded
  case failed
  case terminating
  case finalizing
  case terminated
  case completed
  case crashLoopBackOff = "crash-loop-back-off"
  case error
  case containerCreating = "container-creating"
  case containerEphemeral = "container-ephemeral"
  case unknown

  /// Reads a status name the way the list styles do: lower case, words joined by dashes
  /// (`Running`, `CrashLoopBackOff` and `crash-loop-back-off` all work).
  public init(statusName: String) {
    let kebab = statusName.reduce(into: "") { result, character in
      if character.isUppercase, let last = result.last, last != "-" {
        result.append("-")
      }
      result.append(character == "_" || character == " " ? "-" : Character(character.lowercased()))
    }
    self = BrickState(rawValue: kebab) ?? .unknown
  }

  enum Shape: Equatable {
    case filled(StatusTone)
    case filledWithRing(fill: StatusTone, ring: StatusTone)
    case outlined(StatusTone)
    case crossed(StatusTone)
    case tinted(StatusTone)
  }

  var shape: Shape {
    switch self {
    case .running: .filled(.ok)
    case .pending: .filled(.warning)
    case .restarted: .filledWithRing(fill: .ok, ring: .warning)
    case .evicted, .crashLoopBackOff, .error: .filled(.error)
    case .waiting: .tinted(.warning)
    case .succeeded, .completed: .filled(.success)
    case .failed: .crossed(.error)
    case .terminating, .finalizing: .filled(.terminated)
    case .terminated: .outlined(.terminated)
    case .containerCreating, .containerEphemeral: .filled(.info)
    case .unknown: .filled(.vague)
    }
  }
}

/// A small square that shows a state by color and shape, one per container in pod lists.
///
/// The color alone does not carry the state: VoiceOver reads `label`, and the pointer shows it
/// as a tooltip.
public struct StatusBrick: View {
  let state: BrickState
  let label: String

  static let size: CGFloat = 8

  public init(_ state: BrickState, label: String) {
    self.state = state
    self.label = label
  }

  public var body: some View {
    brick
      .frame(width: Self.size, height: Self.size)
      .help(label)
      .accessibilityElement()
      .accessibilityLabel(label)
  }

  @ViewBuilder private var brick: some View {
    let square = RoundedRectangle(cornerRadius: 2, style: .continuous)
    switch state.shape {
    case .filled(.vague):
      // The neutral fill is close to the background, so a border keeps the brick visible.
      square.fill(StatusTone.vague.fill)
        .overlay { square.strokeBorder(Color(nsColor: .tertiaryLabelColor), lineWidth: 1) }
    case .filled(let tone):
      square.fill(tone.fill)
    case .filledWithRing(let fill, let ring):
      square.fill(fill.fill)
        .overlay {
          RoundedRectangle(cornerRadius: 3, style: .continuous)
            .stroke(ring.fill, lineWidth: 1)
            .padding(-3.5)
        }
    case .outlined(let tone):
      square.strokeBorder(tone.fill, lineWidth: 1)
    case .crossed(let tone):
      square.fill(tone.fill)
        .overlay {
          Image(systemName: "xmark")
            .resizable()
            .fontWeight(.black)
            .foregroundStyle(.white)
            .padding(1.5)
        }
    case .tinted(let tone):
      square.fill(tone.fill.opacity(0.56))
        .overlay { square.strokeBorder(tone.fill, lineWidth: 1) }
    }
  }
}

#Preview("Status bricks") {
  Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 6) {
    ForEach(BrickState.allCases, id: \.self) { state in
      GridRow {
        StatusBrick(state, label: state.rawValue)
        Text(state.rawValue)
      }
    }
  }
  .padding()
}
