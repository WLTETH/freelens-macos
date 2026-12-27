/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import AppKit
import SwiftUI

/// The icon of a catalog category, in the color of the text around it. An SVG image that cannot
/// be read shows the symbol of an extension.
public struct CatalogCategoryIconView: View {
  let icon: CatalogCategoryIcon

  public init(_ icon: CatalogCategoryIcon) {
    self.icon = icon
  }

  public var body: some View {
    switch icon {
    case .symbol(let name):
      Image(systemName: name)
    case .svg(let svg):
      if let image = Self.image(svg: svg) {
        Image(nsImage: image)
          .resizable()
          .scaledToFit()
      } else {
        Image(systemName: "puzzlepiece.extension")
      }
    }
  }

  /// The SVG image as a template, so that it takes the color of the text, as an icon with
  /// `currentColor` does in the Electron app.
  static func image(svg: String) -> NSImage? {
    guard let image = NSImage(data: Data(svg.utf8)) else { return nil }
    image.isTemplate = true
    return image
  }
}
