/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import SwiftUI

/// The details of a chart or a release at the trailing edge of a Helm page, with the width of the
/// details panel of the resource kit. The panel of the kit is for Kubernetes objects of a registered
/// kind, and Helm charts and releases are no such objects, so the Helm pages show their own next to the
/// list. It closes with Escape and with its close button, as the drawer of the Electron app does.
struct HelmDetailPane<Panel: View>: ViewModifier {
  let isPresented: Bool
  let panel: () -> Panel

  func body(content: Content) -> some View {
    HSplitView {
      content
        .frame(minWidth: 320, maxWidth: .infinity, maxHeight: .infinity)
      if isPresented {
        panel()
          .frame(minWidth: 380, idealWidth: 725, maxHeight: .infinity)
      }
    }
  }
}

extension View {
  func helmDetailPane<Panel: View>(isPresented: Bool, @ViewBuilder panel: @escaping () -> Panel) -> some View {
    modifier(HelmDetailPane(isPresented: isPresented, panel: panel))
  }
}

/// The icon of a chart (`HelmChartIcon`): its image when it has an https or http one that is no SVG,
/// else a generic one.
struct HelmChartIconView: View {
  let imageUrl: String?
  var size: CGFloat = 28

  static func isValidImage(_ url: String?) -> Bool {
    guard let url, let parsed = URL(string: url), let scheme = parsed.scheme?.lowercased() else { return false }
    return (scheme == "http" || scheme == "https") && !url.lowercased().hasSuffix(".svg")
  }

  var body: some View {
    Group {
      if Self.isValidImage(imageUrl), let url = imageUrl.flatMap(URL.init(string:)) {
        AsyncImage(url: url) { phase in
          if let image = phase.image {
            image.resizable().scaledToFit()
          } else {
            placeholder
          }
        }
      } else {
        placeholder
      }
    }
    .frame(width: size, height: size)
    .accessibilityHidden(true)
  }

  private var placeholder: some View {
    Image(systemName: "shippingbox")
      .resizable()
      .scaledToFit()
      .padding(size * 0.12)
      .foregroundStyle(.secondary)
  }
}
