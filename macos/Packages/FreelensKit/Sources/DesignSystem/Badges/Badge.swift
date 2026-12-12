/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import SwiftUI

/// A short value in a rounded neutral box, such as a label, an annotation or a selector.
///
/// A badge shows one line. When the text does not fit and the badge is expandable, a click
/// shows the full text and a second click shows one line again.
public struct Badge: View {
  public enum Size: Sendable {
    case regular
    case small
  }

  let text: String
  let size: Size
  let isFlat: Bool
  let isExpandable: Bool
  let wraps: Bool
  let tone: StatusTone?

  @Environment(\.isEnabled) private var isEnabled
  @Environment(\.colorSchemeContrast) private var contrast
  @State private var isExpanded = false
  @State private var fullWidth: CGFloat = 0
  @State private var shownWidth: CGFloat = 0

  /// - Parameters:
  ///   - text: The value to show.
  ///   - size: `.small` uses the small system font.
  ///   - isFlat: Shows the text without the box.
  ///   - isExpandable: Lets a click show the full text when it does not fit.
  ///   - wraps: Wraps the text instead of cutting it to one line, for badges in a scrolling area.
  ///   - tone: Colors the text with a status color.
  public init(
    _ text: String, size: Size = .regular, isFlat: Bool = false, isExpandable: Bool = true,
    wraps: Bool = false, tone: StatusTone? = nil
  ) {
    self.text = text
    self.size = size
    self.isFlat = isFlat
    self.isExpandable = isExpandable
    self.wraps = wraps
    self.tone = tone
  }

  private var isTruncated: Bool { fullWidth > shownWidth + 0.5 }
  private var canExpand: Bool { isExpandable && !wraps && (isTruncated || isExpanded) }
  private var showsAllText: Bool { wraps || isExpanded }

  public var body: some View {
    label
      .padding(.horizontal, isFlat ? 0 : 5)
      .padding(.vertical, isFlat ? 0 : 2)
      .background {
        if !isFlat {
          RoundedRectangle(cornerRadius: 4, style: .continuous)
            .fill(StatusTone.vague.fill)
            .overlay {
              if contrast == .increased {
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                  .strokeBorder(Color(nsColor: .separatorColor), lineWidth: 1)
              }
            }
        }
      }
      .opacity(isEnabled ? 1 : 0.5)
      .contentShape(Rectangle())
      .onTapGesture { if canExpand { isExpanded.toggle() } }
      .help(isTruncated && !showsAllText ? text : "")
      .accessibilityElement(children: .ignore)
      .accessibilityLabel(text)
      .accessibilityAddTraits(canExpand ? .isButton : [])
      .accessibilityAction(named: isExpanded ? "Show one line" : "Show all") {
        if canExpand { isExpanded.toggle() }
      }
  }

  private var label: some View {
    Text(text)
      .font(size == .small ? .callout : .body)
      .foregroundStyle(tone.map { AnyShapeStyle($0.text) } ?? AnyShapeStyle(.primary))
      .lineLimit(showsAllText ? nil : 1)
      .truncationMode(.tail)
      .fixedSize(horizontal: false, vertical: showsAllText)
      .textSelection(.enabled)
      .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { shownWidth = $0 }
      .background {
        Text(text)
          .font(size == .small ? .callout : .body)
          .fixedSize()
          .hidden()
          .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { fullWidth = $0 }
      }
  }
}

/// Shows `True`, `False` or `-` for a value that may be missing.
public struct BooleanBadge: View {
  let value: Bool?

  public init(_ value: Bool?) {
    self.value = value
  }

  nonisolated public static func text(for value: Bool?) -> String {
    switch value {
    case true: "True"
    case false: "False"
    case nil: "-"
    }
  }

  nonisolated public static func tone(for value: Bool?) -> StatusTone {
    switch value {
    case true: .success
    case false: .error
    case nil: .info
    }
  }

  public var body: some View {
    Badge(Self.text(for: value), tone: Self.tone(for: value))
  }
}

#Preview("Badges") {
  VStack(alignment: .leading, spacing: 8) {
    HStack {
      Badge("app=nginx")
      Badge("tier=frontend", size: .small)
      Badge("flat value", isFlat: true)
      Badge("disabled").disabled(true)
    }
    Badge("kubectl.kubernetes.io/last-applied-configuration={\"apiVersion\":\"v1\",\"kind\":\"Pod\"}")
      .frame(maxWidth: 240, alignment: .leading)
    HStack {
      BooleanBadge(true)
      BooleanBadge(false)
      BooleanBadge(nil)
    }
  }
  .padding()
}
