/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import SwiftUI

/// The rules of the Electron `Avatar` for the initials and the color of an entity.
public enum EntityAvatarStyle {
  /// The hue of the background for `seed`, as `seededColor` in
  /// `packages/core/src/renderer/components/avatar/seeded-color.ts` computes it (FNV-1a over the
  /// UTF-16 code units).
  public static func hue(for seed: String) -> Int {
    var hash: UInt32 = 0x811c_9dc5
    for unit in seed.utf16 {
      hash ^= UInt32(unit)
      hash = hash &* 0x0100_0193
    }
    return Int(hash % 360)
  }

  /// `hsl(hue, 60%, 27%)`, which keeps white text above WCAG AA at every hue.
  public static func seededColor(for seed: String) -> Color {
    // HSL(l: 0.27, s: 0.6) is HSB(s: 0.75, b: 0.432).
    Color(hue: Double(hue(for: seed)) / 360, saturation: 0.75, brightness: 0.432)
  }

  /// The initials of `name`, as `computeDefaultShortName` in
  /// `packages/core/src/common/catalog/helpers.ts` computes them: the first letter of up to three
  /// words split by whitespace, else by dashes and underscores, else by `@`; one word gives its
  /// first two letters.
  public static func defaultShortName(for name: String) -> String {
    guard !name.isEmpty else { return "??" }
    let parts = nameParts(name)
    let first = Array(parts[0])
    // `"ab-"` splits into `["ab", ""]`: an empty second word gives way to the second letter.
    let second = parts.count > 1 && !parts[1].isEmpty ? Array(parts[1]) : Array(first.dropFirst())
    let third = parts.count > 2 ? Array(parts[2]) : []
    return String([first.first, second.first, third.first].compactMap { $0 })
  }

  private static func nameParts(_ name: String) -> [Substring] {
    for separator in [/\s+/, /[-_]+/] {
      let parts = name.split(separator: separator, omittingEmptySubsequences: false)
      if parts.count > 1 { return parts }
    }
    return name.split(separator: /@+/, omittingEmptySubsequences: false)
  }

  /// The background of an avatar: the color the entity names, transparent for an image, and the
  /// seeded color otherwise.
  public static func background(named background: String?, hasImage: Bool, seed: String) -> AnyShapeStyle {
    if let background, !background.isEmpty {
      if background == "transparent" { return AnyShapeStyle(Color.clear) }
      if background.hasPrefix("var(--primary") { return AnyShapeStyle(.tint) }
      if let color = color(hex: background) { return AnyShapeStyle(color) }
    }
    return AnyShapeStyle(hasImage ? Color.clear : seededColor(for: seed))
  }

  /// A color written as `#rgb`, `#rrggbb` or `#rrggbbaa`.
  static func color(hex: String) -> Color? {
    guard hex.hasPrefix("#") else { return nil }
    var digits = String(hex.dropFirst())
    if digits.count == 3 {
      digits = digits.map { "\($0)\($0)" }.joined()
    }
    guard digits.count == 6 || digits.count == 8, let value = UInt64(digits, radix: 16) else { return nil }
    let rgb = digits.count == 8 ? value >> 8 : value
    let alpha = digits.count == 8 ? Double(value & 0xFF) / 255 : 1
    return Color(
      .sRGB, red: Double((rgb >> 16) & 0xFF) / 255, green: Double((rgb >> 8) & 0xFF) / 255,
      blue: Double(rgb & 0xFF) / 255, opacity: alpha)
  }

  /// The SF Symbol for a Material icon name that a built-in entity uses.
  public static func symbol(forMaterial material: String) -> String {
    switch material {
    case "home": "house"
    case "view_list": "list.bullet"
    case "extension": "puzzlepiece.extension"
    case "terminal": "terminal"
    case "settings": "gearshape"
    case "public": "globe"
    default: "questionmark.square.dashed"
    }
  }
}

/// The square icon of an entity: an image, a symbol, or initials on a colored background.
struct EntityAvatar: View {
  let title: String
  let shortName: String
  let colorSeed: String
  var size: CGFloat = 40
  var imageSrc: String?
  var material: String?
  var background: String?

  var body: some View {
    let hasImage = imageSrc != nil
    RoundedRectangle(cornerRadius: size / 5, style: .continuous)
      .fill(EntityAvatarStyle.background(named: background, hasImage: hasImage, seed: colorSeed))
      .overlay {
        if let image = Self.image(from: imageSrc) {
          Image(nsImage: image).resizable().scaledToFit()
        } else if let material {
          Image(systemName: EntityAvatarStyle.symbol(forMaterial: material))
            .font(.system(size: size * 0.45))
            .foregroundStyle(.white)
        } else {
          Text(shortName)
            .font(.system(size: size * 0.35, weight: .semibold))
            .foregroundStyle(.white)
            .lineLimit(1)
            .minimumScaleFactor(0.5)
            .padding(2)
        }
      }
      .clipShape(RoundedRectangle(cornerRadius: size / 5, style: .continuous))
      .frame(width: size, height: size)
      .accessibilityHidden(true)
  }

  /// The image of a `data:` URL, which is what entities carry as their icon.
  static func image(from src: String?) -> NSImage? {
    guard let src, src.hasPrefix("data:"), let url = URL(string: src), let data = try? Data(contentsOf: url) else {
      return nil
    }
    return NSImage(data: data)
  }
}
