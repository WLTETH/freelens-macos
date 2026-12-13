/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import SwiftUI

/// The welcome page, a column 320 points wide in the middle of the window.
struct WelcomeView: View {
  let feature: WelcomeFeature
  static let width: CGFloat = 320

  var body: some View {
    ScrollView {
      VStack(spacing: 0) {
        if let logo = WelcomeLogo.image {
          Image(nsImage: logo)
            .resizable()
            .scaledToFit()
            .frame(width: 200, height: 200)
            .accessibilityHidden(true)
        }
        Text("Welcome to \(WelcomeFeature.productName)!")
          .font(.title2.weight(.semibold))
          .padding(.top, 15)
          .padding(.bottom, 20)
          .accessibilityAddTraits(.isHeader)
        Text(intro)
          .lineSpacing(4)
          .multilineTextAlignment(.center)
          .fixedSize(horizontal: false, vertical: true)
        VStack(spacing: 7) {
          ForEach(feature.menuItems) { item in
            WelcomeMenuRow(item: item)
          }
        }
        .padding(.top, 20)
      }
      .frame(width: Self.width)
      .padding(.vertical, 24)
      .frame(maxWidth: .infinity, minHeight: 0)
    }
    .defaultScrollAnchor(.center)
    .task { await feature.checkForNewVersion() }
  }

  private var intro: AttributedString {
    var text = AttributedString(
      "To get you started we have auto-detected your clusters in your kubeconfig file and added them to the "
        + "catalog, your centralized view for managing all your cloud-native resources.\n\n"
        + "If you have any questions or feedback, please join us on our ")
    var link = AttributedString("Github repository")
    link.link = WelcomeFeature.discussionsURL
    text.append(link)
    text.append(AttributedString("."))
    return text
  }
}

/// A place to start: its icon, its title and a chevron. The whole row is the button.
struct WelcomeMenuRow: View {
  let item: WelcomeMenuItem
  @State private var isHovered = false

  var body: some View {
    Button(action: item.action) {
      HStack(spacing: 10) {
        Image(systemName: MaterialSymbol.symbol(for: item.icon))
          .frame(width: 20)
        Text(item.title)
          .frame(maxWidth: .infinity, alignment: .leading)
        Image(systemName: "chevron.right")
          .foregroundStyle(.secondary)
      }
      .padding(7)
      .background(
        isHovered ? AnyShapeStyle(.tertiary) : AnyShapeStyle(.quaternary),
        in: RoundedRectangle(cornerRadius: 4, style: .continuous))
      .contentShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
    }
    .buttonStyle(.plain)
    .onHover { isHovered = $0 }
  }
}
