/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation
import SwiftUI

/// One block of a Markdown text: a heading, a paragraph, a list item, a quote or a code block.
struct HelmMarkdownBlock: Identifiable, Equatable {
  enum Kind: Equatable {
    case heading(Int)
    case paragraph
    case listItem(ordered: Bool, ordinal: Int, depth: Int)
    case quote
    case code
    case rule
    case tableRow
  }

  let id: Int
  let kind: Kind
  let text: AttributedString
}

/// Splits Markdown into blocks, which `HelmMarkdownView` draws (`MarkdownViewer`). The Electron app
/// renders the HTML of the whole text; here each block is a native text, so that the text can be
/// selected and read by VoiceOver.
enum HelmMarkdown {
  static func blocks(from markdown: String) -> [HelmMarkdownBlock] {
    guard
      let parsed = try? AttributedString(
        markdown: markdown,
        options: AttributedString.MarkdownParsingOptions(
          allowsExtendedAttributes: true, interpretedSyntax: .full, failurePolicy: .returnPartiallyParsedIfPossible))
    else {
      return markdown.isEmpty ? [] : [HelmMarkdownBlock(id: 0, kind: .paragraph, text: AttributedString(markdown))]
    }
    var blocks: [HelmMarkdownBlock] = []
    var current: (identity: Int, kind: HelmMarkdownBlock.Kind, text: AttributedString)?
    for run in parsed.runs {
      let intent = run.presentationIntent
      let components = intent?.components ?? []
      let identity = components.first?.identity ?? -1
      let kind = Self.kind(of: components)
      let piece = AttributedString(parsed[run.range])
      if let open = current, open.identity == identity {
        current?.text += piece
      } else {
        if let open = current {
          blocks.append(HelmMarkdownBlock(id: blocks.count, kind: open.kind, text: open.text))
        }
        current = (identity, kind, piece)
      }
    }
    if let open = current {
      blocks.append(HelmMarkdownBlock(id: blocks.count, kind: open.kind, text: open.text))
    }
    return blocks.map { block in
      var text = block.text
      // A block ends at its last character: the line breaks that separate blocks are not text.
      while let last = text.characters.last, last == "\n" {
        text.characters.removeLast()
      }
      return HelmMarkdownBlock(id: block.id, kind: block.kind, text: text)
    }
  }

  /// The kind of the block a run belongs to. The components of an intent go from the innermost to the
  /// outermost: a paragraph in a list item in a list.
  private static func kind(of components: [PresentationIntent.IntentType]) -> HelmMarkdownBlock.Kind {
    var leaf: HelmMarkdownBlock.Kind = .paragraph
    var ordinal: Int?
    var ordered: Bool?
    var depth = 0
    var isQuoted = false
    for component in components {
      switch component.kind {
      case .header(let level): leaf = .heading(level)
      case .codeBlock: leaf = .code
      case .thematicBreak: return .rule
      case .tableCell, .tableHeaderRow, .tableRow: leaf = .tableRow
      case .blockQuote: isQuoted = true
      case .listItem(let number):
        depth += 1
        if ordinal == nil { ordinal = number }
      case .orderedList: if ordered == nil, ordinal != nil { ordered = true }
      case .unorderedList: if ordered == nil, ordinal != nil { ordered = false }
      default: break
      }
    }
    guard case .paragraph = leaf else { return leaf }
    if let ordinal { return .listItem(ordered: ordered ?? false, ordinal: ordinal, depth: depth - 1) }
    return isQuoted ? .quote : .paragraph
  }
}

/// The readme of a chart as formatted text.
struct HelmMarkdownView: View {
  let markdown: String

  var body: some View {
    let blocks = HelmMarkdown.blocks(from: markdown)
    VStack(alignment: .leading, spacing: 8) {
      ForEach(blocks) { block in
        view(for: block)
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .textSelection(.enabled)
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("helmchart-readme")
  }

  @ViewBuilder
  private func view(for block: HelmMarkdownBlock) -> some View {
    switch block.kind {
    case .heading(let level):
      Text(block.text)
        .font(Self.headingFont(level))
        .padding(.top, level <= 2 ? 8 : 4)
        .accessibilityAddTraits(.isHeader)
    case .paragraph, .tableRow:
      Text(block.text)
    case .listItem(let ordered, let ordinal, let depth):
      HStack(alignment: .firstTextBaseline, spacing: 6) {
        Text(ordered ? "\(ordinal)." : "\u{2022}")
          .foregroundStyle(.secondary)
          .accessibilityHidden(true)
        Text(block.text)
      }
      .padding(.leading, CGFloat(depth) * 16 + 8)
    case .quote:
      Text(block.text)
        .foregroundStyle(.secondary)
        .padding(.leading, 10)
        .overlay(alignment: .leading) { Rectangle().fill(.quaternary).frame(width: 3) }
    case .code:
      ScrollView(.horizontal) {
        Text(block.text)
          .font(.system(.callout, design: .monospaced))
          .padding(8)
      }
      .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 6))
    case .rule:
      Divider()
    }
  }

  static func headingFont(_ level: Int) -> Font {
    switch level {
    case 1: .title.weight(.semibold)
    case 2: .title2.weight(.semibold)
    case 3: .title3.weight(.semibold)
    default: .headline
    }
  }
}
