/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import SwiftUI

/// The zoom levels of the window, in percent: the steps of Chromium's own zoom, as in
/// `packages/core/src/features/zoom/common/zoom-steps.ts`.
public enum ZoomSteps {
  public static let steps = [67, 75, 80, 90, 100, 110, 125, 150, 175, 200]
  public static let `default` = 100

  public static func isStep(_ value: Int) -> Bool {
    steps.contains(value)
  }

  /// The next larger step, or the last one when there is none.
  public static func next(after zoom: Int) -> Int {
    steps.first { $0 > zoom } ?? steps[steps.count - 1]
  }

  /// The next smaller step, or the first one when there is none.
  public static func previous(before zoom: Int) -> Int {
    steps.last { $0 < zoom } ?? steps[0]
  }

  /// The scale for a zoom in percent.
  public static func factor(for zoom: Int) -> Double {
    Double(zoom) / 100
  }

  /// The zoom the user store holds, as `fromStore` of the `zoom` preference reads it: a step, or
  /// the default for anything else or nothing.
  public static func stored(_ value: Int?) -> Int {
    guard let value, isStep(value) else { return `default` }
    return value
  }
}

/// Shows its content at a zoom, as `webContents.setZoomFactor` does for the page of the Electron
/// app: the content lays out in a frame that is the size of the space divided by the factor, and
/// the result scales up to fill the space.
struct ZoomedContent<Content: View>: View {
  let factor: Double
  @ViewBuilder let content: Content

  var body: some View {
    if factor == 1 {
      content
    } else {
      GeometryReader { proxy in
        content
          .frame(width: proxy.size.width / factor, height: proxy.size.height / factor)
          .scaleEffect(factor, anchor: .topLeading)
          .frame(width: proxy.size.width, height: proxy.size.height, alignment: .topLeading)
      }
    }
  }
}

extension View {
  /// Shows the view at a zoom in percent. 100 leaves it as it is.
  public func zoomed(_ zoom: Int) -> some View {
    ZoomedContent(factor: ZoomSteps.factor(for: zoom)) { self }
  }
}
