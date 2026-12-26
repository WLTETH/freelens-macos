// swift-tools-version: 6.4
/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import PackageDescription

let package = Package(
  name: "FreelensKit",
  platforms: [.macOS(.v27)],
  products: [
    .library(name: "SidecarClient", targets: ["SidecarClient"]),
    .library(name: "KubeKit", targets: ["KubeKit"]),
    .library(name: "DesignSystem", targets: ["DesignSystem"]),
    .library(name: "AppFeatures", targets: ["AppFeatures"]),
    .library(name: "ExtensionBridge", targets: ["ExtensionBridge"]),
  ],
  dependencies: [
    .package(url: "https://github.com/migueldeicaza/SwiftTerm.git", .upToNextMinor(from: "1.18.0")),
    // The YAML parser of the editors of the dock.
    .package(url: "https://github.com/jpsim/Yams.git", from: "6.0.0"),
  ],
  targets: [
    .target(name: "SidecarClient"),
    .target(name: "KubeKit", dependencies: ["SidecarClient"]),
    .target(name: "DesignSystem"),
    .target(name: "ExtensionBridge", dependencies: ["SidecarClient", "DesignSystem"]),
    .target(
      name: "AppFeatures",
      dependencies: [
        "SidecarClient", "KubeKit", "DesignSystem", "ExtensionBridge",
        .product(name: "SwiftTerm", package: "SwiftTerm"),
        .product(name: "Yams", package: "Yams"),
      ],
      exclude: ["Cluster/Resources/README.md", "Dock/README.md"],
      resources: [.copy("Dock/Editors/Templates")]),
    .testTarget(name: "SidecarClientTests", dependencies: ["SidecarClient"]),
    .testTarget(name: "KubeKitTests", dependencies: ["KubeKit"]),
    .testTarget(name: "DesignSystemTests", dependencies: ["DesignSystem"]),
    .testTarget(name: "AppFeaturesTests", dependencies: ["AppFeatures"]),
    .testTarget(name: "ExtensionBridgeTests", dependencies: ["ExtensionBridge"]),
  ]
)
