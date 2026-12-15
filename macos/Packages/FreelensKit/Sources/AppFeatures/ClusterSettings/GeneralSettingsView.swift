/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import AppKit
import DesignSystem
import SwiftUI

/// The colors an icon can take (`iconColors` in `icon-colors.ts`).
struct IconColorChoice: Identifiable, Equatable {
  let name: String
  let value: String
  var id: String { value }

  static let all: [IconColorChoice] = [
    .init(name: "Red", value: "hsl(0, 60%, 27%)"),
    .init(name: "Orange", value: "hsl(25, 60%, 27%)"),
    .init(name: "Olive", value: "hsl(55, 60%, 27%)"),
    .init(name: "Green", value: "hsl(125, 60%, 27%)"),
    .init(name: "Teal", value: "hsl(175, 60%, 27%)"),
    .init(name: "Blue", value: "hsl(215, 60%, 27%)"),
    .init(name: "Indigo", value: "hsl(250, 60%, 27%)"),
    .init(name: "Purple", value: "hsl(285, 60%, 27%)"),
    .init(name: "Pink", value: "hsl(325, 60%, 27%)"),
    .init(name: "Gray", value: "hsl(0, 0%, 27%)"),
  ]

  /// The color of a `hsl(h, s%, l%)` or `#rrggbb` text, or `nil` for any other text.
  static func color(from text: String) -> Color? {
    if text.hasPrefix("#") { return EntityAvatarStyle.color(hex: text) }
    guard text.hasPrefix("hsl("), text.hasSuffix(")") else { return nil }
    let numbers = text.dropFirst(4).dropLast().split(separator: ",").compactMap {
      Double($0.trimmingCharacters(in: CharacterSet(charactersIn: "% ")))
    }
    guard numbers.count == 3 else { return nil }
    let hue = numbers[0] / 360
    let saturation = numbers[1] / 100
    let lightness = numbers[2] / 100
    let brightness = lightness + saturation * min(lightness, 1 - lightness)
    let hsbSaturation = brightness == 0 ? 0 : 2 * (1 - lightness / brightness)
    return Color(hue: hue, saturation: hsbSaturation, brightness: brightness)
  }

  /// `#rrggbb` for the color a picker gives.
  static func hex(of color: Color) -> String? {
    guard let rgb = NSColor(color).usingColorSpace(.sRGB) else { return nil }
    func byte(_ value: CGFloat) -> Int { Int((value * 255).rounded()) }
    return String(format: "#%02x%02x%02x", byte(rgb.redComponent), byte(rgb.greenComponent), byte(rgb.blueComponent))
  }
}

/// Tells a color the user picked from one the page set itself when it opened.
enum CustomColorCommit {
  /// Whether a change of the custom color is saved. The color that the page seeded from the saved
  /// icon is not: opening the page must not rewrite what is saved.
  static func shouldSave(hex: String?, seeded: String?) -> Bool {
    guard let hex else { return false }
    return hex != seeded
  }
}

/// The General page: name, label, icon and the kubeconfig of the cluster.
struct GeneralSettingsView: View {
  let context: EntitySettingContext
  @State private var customColor = Color.gray
  @State private var customCommit: Task<Void, Never>?
  /// The hex of the custom color the page showed when it opened. A change to it is not the user's.
  @State private var seededHex: String?

  private var id: String { context.entity.uid }
  private var preferences: ClusterPreferences { context.store.model.preferences(of: id) ?? ClusterPreferences() }

  var body: some View {
    let icon = preferences.icon.text
    let hasImage = icon?.hasPrefix("data:") ?? false
    let listed = icon.map { value in IconColorChoice.all.contains { $0.value == value } } ?? false
    let custom = (icon != nil && !hasImage && !listed) ? icon : nil

    Form {
      SettingSection(title: "Cluster Name") {
        CommitTextField(
          "Cluster Name", saved: preferences.clusterName.flatMap { $0.isEmpty ? nil : $0 } ?? context.entity.name
        ) { context.actions.saveName($0, of: id) }
      }
      SettingSection(title: "Label") {
        CommitTextField(
          "Label", saved: preferences.iconShortName.text ?? "",
          prompt: EntityAvatarStyle.defaultShortName(for: context.entity.name).uppercased(), maxLength: 3
        ) { context.actions.saveShortName($0, of: id) }
      }
      Section("Icon") {
        HStack {
          Button {
            Task { await context.actions.pickIconImage(of: id) }
          } label: {
            EntityAvatar(
              title: context.entity.name, shortName: context.entity.displayShortName,
              colorSeed: "\(context.entity.name)-\(context.entity.source ?? "")", size: 53,
              imageSrc: context.entity.iconSrc, material: context.entity.iconMaterial,
              background: context.entity.iconBackground)
          }
          .buttonStyle(.plain)
          .accessibilityLabel("Choose an icon image")
          Spacer()
        }
      }
      Section("Icon Color") {
        FlowLayout(spacing: 8) {
          swatch(
            "Auto", help: "Pick a color automatically from the name of the cluster", selected: icon == nil,
            fill: nil
          ) {
            if icon != nil { context.actions.setIcon(nil, of: id) }
          }
          ForEach(IconColorChoice.all) { choice in
            swatch(
              choice.name, help: choice.name, selected: !hasImage && icon == choice.value,
              fill: IconColorChoice.color(from: choice.value)
            ) { context.actions.setIcon(choice.value, of: id) }
          }
          HStack(spacing: 4) {
            ColorPicker("Custom", selection: $customColor, supportsOpacity: false).labelsHidden()
            Text("Custom").font(.callout)
          }
          .help("Pick any color from the RGB palette, or enter its hex code")
          .onChange(of: customColor) { _, color in
            customCommit?.cancel()
            let hex = IconColorChoice.hex(of: color)
            guard CustomColorCommit.shouldSave(hex: hex, seeded: seededHex) else { return }
            customCommit = Task {
              try? await Task.sleep(for: .milliseconds(400))
              guard !Task.isCancelled, let hex else { return }
              seededHex = nil
              context.actions.setIcon(hex, of: id)
            }
          }
          swatch(
            "Icon", help: "Use an image instead of a solid color", selected: hasImage, fill: nil
          ) {
            Task { await context.actions.pickIconImage(of: id) }
          }
        }
        .onAppear {
          if let custom, let color = IconColorChoice.color(from: custom) {
            seededHex = IconColorChoice.hex(of: color)
            customColor = color
          }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Icon color")
      }
      Section("Kubeconfig") {
        if let path = context.store.model.kubeConfigPath(of: id) {
          Button {
            context.actions.environment.revealInFinder(path)
          } label: {
            Text(path).lineLimit(2).truncationMode(.middle).multilineTextAlignment(.leading)
          }
          .buttonStyle(.link)
          .help("Show in Finder")
        }
      }
    }
    .settingsForm()
  }

  @ViewBuilder
  private func swatch(
    _ name: String, help: String, selected: Bool, fill: Color?, action: @escaping () -> Void
  ) -> some View {
    if let fill {
      Button(action: action) {
        Circle().fill(fill).frame(width: 22, height: 22)
          .overlay { if selected { Image(systemName: "checkmark").font(.caption.bold()).foregroundStyle(.white) } }
          .padding(2)
          .overlay { Circle().strokeBorder(selected ? AnyShapeStyle(.tint) : AnyShapeStyle(.clear), lineWidth: 2) }
      }
      .buttonStyle(.plain)
      .help(help)
      .accessibilityLabel(name)
      .accessibilityAddTraits(selected ? .isSelected : [])
    } else {
      Button(name, action: action)
        .buttonStyle(.bordered)
        .controlSize(.small)
        .foregroundStyle(selected ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary))
        .help(help)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
  }
}
