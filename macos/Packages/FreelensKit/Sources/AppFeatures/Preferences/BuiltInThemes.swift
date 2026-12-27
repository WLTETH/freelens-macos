/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

/// The built-in themes of `packages/core/src/features/theme/files/common/*.theme.yaml`, in the
/// order of `builtInThemes`, with the colors their previews use. A color a theme does not set is
/// the one of the default theme, as `resolveThemeVariant` fills it in.
let builtInThemeData: [BuiltInThemeData] = [
    BuiltInThemeData(
      name: "freelens", displayName: "Freelens",
      description: "The default Freelens theme", author: "Freelens Authors",
      dark: ThemePreviewColors(
        mainBackground: "#1e2124",
        sidebarBackground: "#36393e",
        primary: "#00a7a0",
        textColorPrimary: "#8e9297",
        contentColor: "#262b2f",
        textColorAccent: "#ffffff",
        textColorSecondary: "#a0a0a0",
        buttonPrimaryBackground: "#00a7a0"),
      light: ThemePreviewColors(
        mainBackground: "#f1f1f1",
        sidebarBackground: "#e8e8e8",
        primary: "#00a7a0",
        textColorPrimary: "#555555",
        contentColor: "#ffffff",
        textColorAccent: "#222222",
        textColorSecondary: "#51575d",
        buttonPrimaryBackground: "#00a7a0")
    ),
    BuiltInThemeData(
      name: "ayu", displayName: "Ayu",
      description: "Ayu Dark and Ayu Light, after the Ayu color scheme (ayutheme.com)", author: "Freelens Authors",
      dark: ThemePreviewColors(
        mainBackground: "#0d1017",
        sidebarBackground: "#141821",
        primary: "#e6b450",
        textColorPrimary: "#bfbdb6",
        contentColor: "#141821",
        textColorAccent: "#ffffff",
        textColorSecondary: "#bfbdb6b3",
        buttonPrimaryBackground: "#e6b450"),
      light: ThemePreviewColors(
        mainBackground: "#f8f9fa",
        sidebarBackground: "#ebeef0",
        primary: "#f29718",
        textColorPrimary: "#5c6166",
        contentColor: "#ffffff",
        textColorAccent: "#020a12",
        textColorSecondary: "#5c6166b3",
        buttonPrimaryBackground: "#f29718")
    ),
    BuiltInThemeData(
      name: "ayu-mirage", displayName: "Ayu Mirage",
      description: "Ayu Mirage and Ayu Light, after the Ayu color scheme (ayutheme.com)", author: "Freelens Authors",
      dark: ThemePreviewColors(
        mainBackground: "#1f2430",
        sidebarBackground: "#282e3b",
        primary: "#ffcc66",
        textColorPrimary: "#cccac2",
        contentColor: "#282e3b",
        textColorAccent: "#ffffff",
        textColorSecondary: "#cccac2b3",
        buttonPrimaryBackground: "#ffcc66"),
      light: ThemePreviewColors(
        mainBackground: "#f8f9fa",
        sidebarBackground: "#ebeef0",
        primary: "#f29718",
        textColorPrimary: "#5c6166",
        contentColor: "#ffffff",
        textColorAccent: "#020a12",
        textColorSecondary: "#5c6166b3",
        buttonPrimaryBackground: "#f29718")
    ),
    BuiltInThemeData(
      name: "dracula", displayName: "Dracula",
      description: "Dracula Classic and Alucard Classic, after the Dracula theme (draculatheme.com)", author: "Freelens Authors",
      dark: ThemePreviewColors(
        mainBackground: "#282a36",
        sidebarBackground: "#21222c",
        primary: "#bd93f9",
        textColorPrimary: "#c5c8d6",
        contentColor: "#282a36",
        textColorAccent: "#f8f8f2",
        textColorSecondary: "#bfc3dd",
        buttonPrimaryBackground: "#bd93f9"),
      light: ThemePreviewColors(
        mainBackground: "#fffbeb",
        sidebarBackground: "#ece9df",
        primary: "#644ac9",
        textColorPrimary: "#2c2b31",
        contentColor: "#fffbeb",
        textColorAccent: "#1f1f1f",
        textColorSecondary: "#2c2b31b3",
        buttonPrimaryBackground: "#644ac9")
    ),
    BuiltInThemeData(
      name: "graphite", displayName: "Graphite",
      description: "Graphite and Graphite Light, after the Graphite theme for Home Assistant by Tilman Griesel (graphite.rocketengine.io)", author: "Freelens Authors",
      dark: ThemePreviewColors(
        mainBackground: "#101215",
        sidebarBackground: "#101215",
        primary: "#e08a00",
        textColorPrimary: "#e4e4e7",
        contentColor: "#1c1d21",
        textColorAccent: "#f0f3ff",
        textColorSecondary: "#8a8c99",
        buttonPrimaryBackground: "#e08a00"),
      light: ThemePreviewColors(
        mainBackground: "#eaebee",
        sidebarBackground: "#eaebee",
        primary: "#ee9300",
        textColorPrimary: "#131536",
        contentColor: "#f5f5f5",
        textColorAccent: "#000000",
        textColorSecondary: "#1c1e3d",
        buttonPrimaryBackground: "#ee9300")
    ),
    BuiltInThemeData(
      name: "catppuccin", displayName: "Catppuccin",
      description: "Catppuccin Mocha and Latte, after the Catppuccin theme (catppuccin.com)", author: "Freelens Authors",
      dark: ThemePreviewColors(
        mainBackground: "#1e1e2e",
        sidebarBackground: "#181825",
        primary: "#cba6f7",
        textColorPrimary: "#bac2de",
        contentColor: "#1e1e2e",
        textColorAccent: "#cdd6f4",
        textColorSecondary: "#a6adc8",
        buttonPrimaryBackground: "#cba6f7"),
      light: ThemePreviewColors(
        mainBackground: "#eff1f5",
        sidebarBackground: "#e6e9ef",
        primary: "#8839ef",
        textColorPrimary: "#4c4f69",
        contentColor: "#eff1f5",
        textColorAccent: "#4c4f69",
        textColorSecondary: "#5c5f77",
        buttonPrimaryBackground: "#8839ef")
    ),
    BuiltInThemeData(
      name: "solarized", displayName: "Solarized",
      description: "Solarized Dark and Solarized Light, after Solarized by Ethan Schoonover (ethanschoonover.com/solarized)", author: "Freelens Authors",
      dark: ThemePreviewColors(
        mainBackground: "#002b36",
        sidebarBackground: "#002b36",
        primary: "#268bd2",
        textColorPrimary: "#839496",
        contentColor: "#002b36",
        textColorAccent: "#93a1a1",
        textColorSecondary: "#839496",
        buttonPrimaryBackground: "#268bd2"),
      light: ThemePreviewColors(
        mainBackground: "#fdf6e3",
        sidebarBackground: "#fdf6e3",
        primary: "#268bd2",
        textColorPrimary: "#586e75",
        contentColor: "#fdf6e3",
        textColorAccent: "#073642",
        textColorSecondary: "#586e75",
        buttonPrimaryBackground: "#268bd2")
    ),
    BuiltInThemeData(
      name: "high-contrast", displayName: "High Contrast",
      description: "High Contrast Dark and High Contrast Light, with text at the WCAG AAA contrast and borders at 3:1", author: "Freelens Authors",
      dark: ThemePreviewColors(
        mainBackground: "#000000",
        sidebarBackground: "#000000",
        primary: "#00e5ff",
        textColorPrimary: "#ffffff",
        contentColor: "#000000",
        textColorAccent: "#ffffff",
        textColorSecondary: "#e6e6e6",
        buttonPrimaryBackground: "#00e5ff"),
      light: ThemePreviewColors(
        mainBackground: "#ffffff",
        sidebarBackground: "#ffffff",
        primary: "#0037a6",
        textColorPrimary: "#000000",
        contentColor: "#ffffff",
        textColorAccent: "#000000",
        textColorSecondary: "#1a1a1a",
        buttonPrimaryBackground: "#0037a6")
    ),
]
