/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import SwiftUI

/// One property of an object in the detail panel: the name on the left, the value on the right,
/// and a faint rule below. The name takes 30% of the width.
public struct DetailRow<Value: View>: View {
  let name: String?
  let value: Value

  public init(_ name: String?, @ViewBuilder value: () -> Value) {
    self.name = name
    self.value = value()
  }

  public var body: some View {
    VStack(spacing: 0) {
      DetailRowLayout(hasName: name != nil) {
        if let name {
          Text(name)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        value
          .foregroundStyle(.primary)
          .frame(maxWidth: .infinity, alignment: .leading)
          .textSelection(.enabled)
      }
      .padding(.vertical, 8)
      Divider()
    }
    .accessibilityElement(children: .combine)
  }
}

extension DetailRow where Value == Text {
  /// A row with a text value. An empty value shows a dash.
  public init(_ name: String?, value: String?) {
    self.init(name) {
      Text(value.flatMap { $0.isEmpty ? nil : $0 } ?? "—")
    }
  }
}

/// A row whose value is a set of badges, such as labels or annotations. It shows nothing when there
/// are no labels.
public struct DetailLabelsRow: View {
  let name: String
  let labels: [String]

  public init(_ name: String, labels: [String]) {
    self.name = name
    self.labels = labels
  }

  /// A row with no labels is left out, as in the Electron app.
  public var isShown: Bool { !labels.isEmpty }

  public var body: some View {
    if isShown {
      DetailRow(name) {
        FlowLayout(spacing: 4) {
          ForEach(Array(labels.enumerated()), id: \.offset) { _, label in
            Badge(label)
          }
        }
      }
    }
  }
}

/// A heading between groups of rows.
public struct DetailSectionTitle: View {
  public enum Size: Sendable {
    case title
    case subtitle
  }

  let text: String
  let size: Size

  public init(_ text: String, size: Size = .title) {
    self.text = text
    self.size = size
  }

  public var body: some View {
    Text(text)
      .font(size == .title ? .headline : .subheadline.weight(.semibold))
      .foregroundStyle(size == .title ? .primary : .secondary)
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(.top, size == .title ? 20 : 12)
      .padding(.bottom, 4)
      .accessibilityAddTraits(.isHeader)
  }
}

/// A row that hides a long value until the user asks for it, such as the arguments of a container.
public struct DetailDisclosureRow<Content: View>: View {
  let name: String
  let content: Content
  @State private var isExpanded = false

  public init(_ name: String, @ViewBuilder content: () -> Content) {
    self.name = name
    self.content = content()
  }

  public var body: some View {
    VStack(alignment: .leading, spacing: 4) {
      HStack(spacing: 8) {
        Text(name).foregroundStyle(.secondary)
        Button {
          isExpanded.toggle()
        } label: {
          HStack(spacing: 2) {
            Text(isExpanded ? "Hide" : "Show")
            Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
              .imageScale(.small)
          }
        }
        .buttonStyle(.link)
        .accessibilityLabel(name)
        .accessibilityValue(isExpanded ? "Shown" : "Hidden")
      }
      if isExpanded {
        content
      }
    }
    .padding(.vertical, 8)
  }
}

struct DetailRowLayout: Layout {
  let hasName: Bool
  let spacing: CGFloat = 8

  func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
    let width = proposal.width ?? 400
    let (nameWidth, valueWidth) = widths(total: width)
    var height: CGFloat = 0
    for (index, subview) in subviews.enumerated() {
      let proposed = ProposedViewSize(width: index == 0 && hasName ? nameWidth : valueWidth, height: nil)
      height = max(height, subview.sizeThatFits(proposed).height)
    }
    return CGSize(width: width, height: height)
  }

  func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
    let (nameWidth, valueWidth) = widths(total: bounds.width)
    var x = bounds.minX
    for (index, subview) in subviews.enumerated() {
      let width = index == 0 && hasName ? nameWidth : valueWidth
      subview.place(at: CGPoint(x: x, y: bounds.minY), proposal: ProposedViewSize(width: width, height: nil))
      x += width + spacing
    }
  }

  private func widths(total: CGFloat) -> (CGFloat, CGFloat) {
    guard hasName else {
      return (0, total)
    }
    let name = (total * 0.3).rounded(.down)
    return (name, max(0, total - name - spacing))
  }
}

/// Places views in rows and starts a new row when the next view does not fit.
public struct FlowLayout: Layout {
  let spacing: CGFloat

  public init(spacing: CGFloat = 4) {
    self.spacing = spacing
  }

  public func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
    let rows = arrange(width: proposal.width ?? .infinity, subviews: subviews)
    let width = rows.map(\.width).max() ?? 0
    let height = rows.map(\.height).reduce(0, +) + spacing * CGFloat(max(0, rows.count - 1))
    return CGSize(width: proposal.width ?? width, height: height)
  }

  public func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
    var y = bounds.minY
    for row in arrange(width: bounds.width, subviews: subviews) {
      var x = bounds.minX
      for (index, size) in zip(row.indices, row.sizes) {
        subviews[index].place(
          at: CGPoint(x: x, y: y), proposal: ProposedViewSize(width: size.width, height: size.height))
        x += size.width + spacing
      }
      y += row.height + spacing
    }
  }

  struct Row {
    var indices: [Int] = []
    var sizes: [CGSize] = []
    var width: CGFloat = 0
    var height: CGFloat = 0
  }

  func arrange(width: CGFloat, subviews: Subviews) -> [Row] {
    var rows: [Row] = []
    var row = Row()
    for (index, subview) in subviews.enumerated() {
      var size = subview.sizeThatFits(.unspecified)
      size.width = min(size.width, width)
      let needed = row.indices.isEmpty ? size.width : row.width + spacing + size.width
      if needed > width, !row.indices.isEmpty {
        rows.append(row)
        row = Row()
      }
      row.width = row.indices.isEmpty ? size.width : row.width + spacing + size.width
      row.height = max(row.height, size.height)
      row.indices.append(index)
      row.sizes.append(size)
    }
    if !row.indices.isEmpty {
      rows.append(row)
    }
    return rows
  }
}
