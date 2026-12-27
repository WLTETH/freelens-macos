/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import AppKit
import SwiftUI

/// The Personalization tab (`preference-items/personalization`).
struct PersonalizationPreferencesPage: View {
  let model: PreferencesModel

  private var theme: AvailableTheme { model.themes.theme(named: model.preferences.theme) }

  var body: some View {
    PreferencePage {
      variantSection
      PreferenceSection(title: "Accent color") {
        AccentColorRow(model: model, variant: .dark, theme: theme)
        AccentColorRow(model: model, variant: .light, theme: theme)
      }
      PreferenceSection(
        title: "Zoom", hint: "Applies to every window. Zoom In, Zoom Out and Actual Size in the View menu change it too."
      ) {
        ZoomRow(model: model)
      }
      PreferenceSection(
        title: "Overview style",
        hint: "How the cluster and workloads overviews show their numbers: as ring and pie charts, or as cards."
      ) {
        Picker("Overview style", selection: model.binding(\.overviewStyle, PreferenceChange.overviewStyle)) {
          Text("Charts").tag(OverviewStyle.charts)
          Text("Cards").tag(OverviewStyle.cards)
        }
        .pickerStyle(.radioGroup)
        .labelsHidden()
      }
      ThemeGallerySection(model: model)
    }
  }

  @ViewBuilder private var variantSection: some View {
    let variants = theme.variants.map(\.variant)
    let single = variants.count == 1 ? variants[0] : nil
    PreferenceSection(
      title: "Variant",
      hint: single.map { "\(theme.displayName) has only a \($0.rawValue) variant." }
        ?? "System follows the light or dark mode of the operating system."
    ) {
      Picker(
        "Variant",
        selection: Binding(
          get: { single.map { ThemeVariant(rawValue: $0.rawValue) ?? .system } ?? model.preferences.themeVariant },
          set: { model.change(.themeVariant($0)) })
      ) {
        Text("System").tag(ThemeVariant.system)
        Text("Dark").tag(ThemeVariant.dark)
        Text("Light").tag(ThemeVariant.light)
      }
      .pickerStyle(.segmented)
      .labelsHidden()
      .disabled(single != nil)
    }
  }
}

/// The accent color of one variant: the accent of the theme, the listed colors, or any color.
private struct AccentColorRow: View {
  let model: PreferencesModel
  let variant: TerminalThemeVariant
  let theme: AvailableTheme
  @State private var pendingCustom: Task<Void, Never>?

  private var chosen: String? {
    let value = variant == .dark ? model.preferences.accentColorDark : model.preferences.accentColorLight
    return value?.isEmpty == false ? value : nil
  }

  private var themeAccent: String { theme.colors(for: variant)?.primary ?? "#808080" }

  private func set(_ color: String?) {
    model.change(variant == .dark ? .accentColorDark(color) : .accentColorLight(color))
  }

  var body: some View {
    LabeledContent(variant == .dark ? "Dark" : "Light") {
      HStack(spacing: 6) {
        Button {
          set(nil)
        } label: {
          Text("Theme")
            .font(.callout)
            .padding(.horizontal, 8)
            .frame(height: 22)
            .foregroundStyle(HexColor.textColor(onAccent: themeAccent))
            .background(HexColor.color(themeAccent), in: .capsule)
            .overlay { SelectionRing(isSelected: chosen == nil, shape: Capsule()) }
        }
        .buttonStyle(.plain)
        .help("The accent of the \(theme.displayName) theme")
        .accessibilityLabel("Theme: the accent of the \(theme.displayName) theme")
        .accessibilityAddTraits(chosen == nil ? .isSelected : [])

        ForEach(AccentColors.options, id: \.value) { option in
          Button {
            set(option.value)
          } label: {
            Circle()
              .fill(HexColor.color(option.value))
              .frame(width: 22, height: 22)
              .overlay { SelectionRing(isSelected: chosen == option.value, shape: Circle()) }
          }
          .buttonStyle(.plain)
          .help(option.label)
          .accessibilityLabel(option.label)
          .accessibilityAddTraits(chosen == option.value ? .isSelected : [])
        }

        ColorPicker(
          "Custom color",
          selection: Binding(
            get: { HexColor.color(AccentColors.isCustom(chosen) ? chosen! : (chosen ?? themeAccent)) },
            set: { color in
              // The picker changes the color while it is dragged; the color is saved once it rests.
              pendingCustom?.cancel()
              pendingCustom = Task {
                try? await Task.sleep(for: .milliseconds(400))
                guard !Task.isCancelled, let hex = HexColor.hex(color) else { return }
                set(hex)
              }
            }),
          supportsOpacity: false
        )
        .labelsHidden()
        .overlay { SelectionRing(isSelected: AccentColors.isCustom(chosen), shape: RoundedRectangle(cornerRadius: 6)) }
        .help("Custom color")
        .accessibilityAddTraits(AccentColors.isCustom(chosen) ? .isSelected : [])
      }
    }
    .accessibilityElement(children: .contain)
    .accessibilityLabel("Accent color of the \(variant.rawValue) theme")
  }
}

/// The ring around the swatch that is selected.
private struct SelectionRing<RingShape: InsettableShape>: View {
  let isSelected: Bool
  let shape: RingShape

  var body: some View {
    if isSelected {
      shape.inset(by: -3).stroke(Color.primary, lineWidth: 2)
    }
  }
}

/// The zoom slider. It snaps to the steps, and the zoom changes when the slider is released, as
/// zooming under the pointer would move the slider itself.
private struct ZoomRow: View {
  let model: PreferencesModel
  @State private var dragged: Int?
  @State private var isDragging = false

  private var shown: Int { dragged ?? model.preferences.zoom }

  var body: some View {
    HStack(spacing: 12) {
      Slider(
        value: Binding(
          get: { Double(ZoomSteps.steps.firstIndex(of: shown) ?? 4) },
          set: { index in
            let step = ZoomSteps.steps[min(ZoomSteps.steps.count - 1, max(0, Int(index.rounded())))]
            dragged = step
            if !isDragging { commit(step) }
          }),
        in: 0...Double(ZoomSteps.steps.count - 1), step: 1
      ) {
        Text("Zoom")
      } onEditingChanged: { editing in
        isDragging = editing
        if !editing, let dragged { commit(dragged) }
      }
      .labelsHidden()
      .accessibilityValue("\(shown)%")
      Text("\(shown)%")
        .monospacedDigit()
        .frame(width: 48, alignment: .trailing)
        .accessibilityHidden(true)
      Button("Reset") { commit(ZoomSteps.default) }
        .disabled(shown == ZoomSteps.default)
    }
  }

  private func commit(_ step: Int) {
    dragged = nil
    model.change(.zoom(step))
  }
}

/// Colors from the hex codes of the themes.
enum HexColor {
  /// The color of `#rgb`, `#rrggbb` or `#rrggbbaa`, gray for anything else.
  static func color(_ hex: String) -> Color {
    guard let (red, green, blue, alpha) = components(hex) else { return .gray }
    return Color(.sRGB, red: red, green: green, blue: blue, opacity: alpha)
  }

  static func components(_ hex: String) -> (Double, Double, Double, Double)? {
    guard hex.hasPrefix("#") else { return nil }
    var digits = String(hex.dropFirst())
    if digits.count == 3 { digits = digits.map { "\($0)\($0)" }.joined() }
    guard digits.count == 6 || digits.count == 8, let value = UInt64(digits, radix: 16) else { return nil }
    let full = digits.count == 6 ? (value << 8) | 0xFF : value
    return (
      Double((full >> 24) & 0xFF) / 255, Double((full >> 16) & 0xFF) / 255, Double((full >> 8) & 0xFF) / 255,
      Double(full & 0xFF) / 255
    )
  }

  /// `#rrggbb` of a color, in lower case.
  static func hex(_ color: Color) -> String? {
    guard let srgb = NSColor(color).usingColorSpace(.sRGB) else { return nil }
    func byte(_ value: CGFloat) -> Int { Int((min(1, max(0, value)) * 255).rounded()) }
    return String(format: "#%02x%02x%02x", byte(srgb.redComponent), byte(srgb.greenComponent), byte(srgb.blueComponent))
  }

  /// White or dark text, whichever reads better on the accent (`getTextColorOnAccent`).
  static func textColor(onAccent hex: String) -> Color {
    guard let (red, green, blue, _) = components(hex) else { return .white }
    let background = luminance(red, green, blue)
    let white = 1.0
    let dark = luminance(0x1E / 255, 0x21 / 255, 0x24 / 255)
    let onWhite = (white + 0.05) / (background + 0.05)
    let onDark = (background + 0.05) / (dark + 0.05)
    return onWhite >= onDark ? .white : Color(.sRGB, red: 0x1E / 255, green: 0x21 / 255, blue: 0x24 / 255)
  }

  static func luminance(_ red: Double, _ green: Double, _ blue: Double) -> Double {
    func channel(_ value: Double) -> Double {
      value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
    }
    return 0.2126 * channel(red) + 0.7152 * channel(green) + 0.0722 * channel(blue)
  }
}
