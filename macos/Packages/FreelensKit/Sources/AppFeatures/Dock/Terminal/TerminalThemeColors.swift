/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

/// The `terminalColors` of the built-in themes, from
/// `packages/core/src/features/theme/files/common/*.theme.yaml`, by theme name and variant.
let builtInTerminalColors: [String: [String: [String: String]]] = [
  "ayu": [
    "dark": [
      "background": "#0d1017", "foreground": "#bfbdb6", "cursor": "#e6b450", "cursorAccent": "#0d1017",
      "selectionBackground": "#3388ff40", "selectionInactiveBackground": "#80b5ff26", "black": "#5a6378",
      "red": "#e6495a", "green": "#97c142", "yellow": "#e89d37", "blue": "#17acf2", "magenta": "#c385fe",
      "cyan": "#84ceb5", "white": "#ffffff", "brightBlack": "#5a6673", "brightRed": "#f07178",
      "brightGreen": "#aad94c", "brightYellow": "#ffb454", "brightBlue": "#59c2ff", "brightMagenta": "#d2a6ff",
      "brightCyan": "#95e6cb", "brightWhite": "#ffffff",
    ],
    "light": [
      "background": "#f8f9fa", "foreground": "#5c6166", "cursor": "#f29718", "cursorAccent": "#f8f9fa",
      "selectionBackground": "#035bd626", "selectionInactiveBackground": "#035bd612", "black": "#000000",
      "red": "#f06b6c", "green": "#6cbf43", "yellow": "#e7a100", "blue": "#21a1e2", "magenta": "#a176cb",
      "cyan": "#4abc96", "white": "#c7c7c7", "brightBlack": "#686868", "brightRed": "#f07171",
      "brightGreen": "#86b300", "brightYellow": "#eba400", "brightBlue": "#22a4e6", "brightMagenta": "#a37acc",
      "brightCyan": "#4cbf99", "brightWhite": "#d1d1d1",
    ],
  ],
  "ayu-mirage": [
    "dark": [
      "background": "#1f2430", "foreground": "#cccac2", "cursor": "#ffcc66", "cursorAccent": "#1f2430",
      "selectionBackground": "#409fff40", "selectionInactiveBackground": "#409fff21", "black": "#707a8c",
      "red": "#f06b5c", "green": "#bfe76d", "yellow": "#e6b752", "blue": "#3bbbf4", "magenta": "#d09ffd",
      "cyan": "#84ceb5", "white": "#d2d6dc", "brightBlack": "#6e7c8f", "brightRed": "#f39184",
      "brightGreen": "#d5ff80", "brightYellow": "#ffcd66", "brightBlue": "#73d0ff", "brightMagenta": "#dfbfff",
      "brightCyan": "#95e6cb", "brightWhite": "#e3e6ea",
    ],
    "light": [
      "background": "#f8f9fa", "foreground": "#5c6166", "cursor": "#f29718", "cursorAccent": "#f8f9fa",
      "selectionBackground": "#035bd626", "selectionInactiveBackground": "#035bd612", "black": "#000000",
      "red": "#f06b6c", "green": "#6cbf43", "yellow": "#e7a100", "blue": "#21a1e2", "magenta": "#a176cb",
      "cyan": "#4abc96", "white": "#c7c7c7", "brightBlack": "#686868", "brightRed": "#f07171",
      "brightGreen": "#86b300", "brightYellow": "#eba400", "brightBlue": "#22a4e6", "brightMagenta": "#a37acc",
      "brightCyan": "#4cbf99", "brightWhite": "#d1d1d1",
    ],
  ],
  "catppuccin": [
    "dark": [
      "background": "#1e1e2e", "foreground": "#cdd6f4", "cursor": "#f5e0dc", "cursorAccent": "#1e1e2e",
      "selectionBackground": "#585b70", "selectionInactiveBackground": "#585b7080", "black": "#45475a",
      "red": "#f38ba8", "green": "#a6e3a1", "yellow": "#f9e2af", "blue": "#89b4fa", "magenta": "#f5c2e7",
      "cyan": "#94e2d5", "white": "#a6adc8", "brightBlack": "#585b70", "brightRed": "#f37799",
      "brightGreen": "#89d88b", "brightYellow": "#ebd391", "brightBlue": "#74a8fc", "brightMagenta": "#f2aede",
      "brightCyan": "#6bd7ca", "brightWhite": "#bac2de",
    ],
    "light": [
      "background": "#eff1f5", "foreground": "#4c4f69", "cursor": "#dc8a78", "cursorAccent": "#eff1f5",
      "selectionBackground": "#acb0be", "selectionInactiveBackground": "#acb0be80", "black": "#5c5f77",
      "red": "#d20f39", "green": "#40a02b", "yellow": "#df8e1d", "blue": "#1e66f5", "magenta": "#ea76cb",
      "cyan": "#179299", "white": "#acb0be", "brightBlack": "#6c6f85", "brightRed": "#de293e",
      "brightGreen": "#49af3d", "brightYellow": "#eea02d", "brightBlue": "#456eff", "brightMagenta": "#fe85d8",
      "brightCyan": "#2d9fa8", "brightWhite": "#bcc0cc",
    ],
  ],
  "dracula": [
    "dark": [
      "background": "#282a36", "foreground": "#f8f8f2", "cursor": "#f8f8f2", "cursorAccent": "#282a36",
      "selectionBackground": "#44475a", "selectionInactiveBackground": "#44475a80", "black": "#21222c",
      "red": "#ff5555", "green": "#50fa7b", "yellow": "#f1fa8c", "blue": "#bd93f9", "magenta": "#ff79c6",
      "cyan": "#8be9fd", "white": "#f8f8f2", "brightBlack": "#6272a4", "brightRed": "#ff6e6e",
      "brightGreen": "#69ff94", "brightYellow": "#ffffa5", "brightBlue": "#d6acff", "brightMagenta": "#ff92df",
      "brightCyan": "#a4ffff", "brightWhite": "#ffffff",
    ],
    "light": [
      "background": "#fffbeb", "foreground": "#1f1f1f", "cursor": "#1f1f1f", "cursorAccent": "#fffbeb",
      "selectionBackground": "#cfcfde", "selectionInactiveBackground": "#cfcfde80", "black": "#fffbeb",
      "red": "#cb3a2a", "green": "#14710a", "yellow": "#846e15", "blue": "#644ac9", "magenta": "#a3144d",
      "cyan": "#036a96", "white": "#1f1f1f", "brightBlack": "#6c664b", "brightRed": "#d74c3d",
      "brightGreen": "#198d0c", "brightYellow": "#9e841a", "brightBlue": "#7862d0", "brightMagenta": "#bf185a",
      "brightCyan": "#047fb4", "brightWhite": "#2c2b31",
    ],
  ],
  "freelens": [
    "dark": [
      "background": "#000000", "foreground": "#ffffff", "cursor": "#ffffff", "cursorAccent": "#000000",
      "selectionBackground": "#264f78", "selectionInactiveBackground": "#264f7880", "black": "#2e3436",
      "red": "#cc0000", "green": "#4e9a06", "yellow": "#c4a000", "blue": "#3465a4", "magenta": "#75507b",
      "cyan": "#06989a", "white": "#d3d7cf", "brightBlack": "#555753", "brightRed": "#ef2929",
      "brightGreen": "#8ae234", "brightYellow": "#fce94f", "brightBlue": "#729fcf", "brightMagenta": "#ad7fa8",
      "brightCyan": "#34e2e2", "brightWhite": "#eeeeec",
    ],
    "light": [
      "background": "#ffffff", "foreground": "#2d2d2d", "cursor": "#2d2d2d", "cursorAccent": "#ffffff",
      "selectionBackground": "#add6ff", "selectionInactiveBackground": "#add6ff80", "black": "#2d2d2d",
      "red": "#cd3734", "green": "#18cf12", "yellow": "#acb300", "blue": "#00a7a0", "magenta": "#c100cd",
      "cyan": "#07c4b9", "white": "#d3d7cf", "brightBlack": "#a8a8a8", "brightRed": "#ff6259",
      "brightGreen": "#5cdb59", "brightYellow": "#f8c000", "brightBlue": "#008db6", "brightMagenta": "#ee55f8",
      "brightCyan": "#50e8df", "brightWhite": "#eeeeec",
    ],
  ],
  "graphite": [
    "dark": [
      "background": "#101215", "foreground": "#e4e4e7", "cursor": "#e08a00", "cursorAccent": "#101215",
      "selectionBackground": "#363743", "selectionInactiveBackground": "#36374380", "black": "#2e3038",
      "red": "#ff6174", "green": "#289e59", "yellow": "#ffeb3b", "blue": "#2196f3", "magenta": "#bd9dff",
      "cyan": "#00bcd4", "white": "#e4e4e7", "brightBlack": "#7b7e8b", "brightRed": "#ff94a1",
      "brightGreen": "#32c770", "brightYellow": "#fff06e", "brightBlue": "#51adf6", "brightMagenta": "#dfd0ff",
      "brightCyan": "#08e3ff", "brightWhite": "#ffffff",
    ],
    "light": [
      "background": "#eaebee", "foreground": "#131536", "cursor": "#131536", "cursorAccent": "#eaebee",
      "selectionBackground": "#c8c8c8", "selectionInactiveBackground": "#c8c8c880", "black": "#131536",
      "red": "#cc0033", "green": "#307933", "yellow": "#896400", "blue": "#0a6cba", "magenta": "#812dfa",
      "cyan": "#007584", "white": "#c8c8c8", "brightBlack": "#676877", "brightRed": "#f5003d",
      "brightGreen": "#3c963f", "brightYellow": "#b28200", "brightBlue": "#0c82e1", "brightMagenta": "#9955fb",
      "brightCyan": "#0099ad", "brightWhite": "#ffffff",
    ],
  ],
  "high-contrast": [
    "dark": [
      "background": "#000000", "foreground": "#ffffff", "cursor": "#00e5ff", "cursorAccent": "#000000",
      "selectionBackground": "#ffffff40", "selectionInactiveBackground": "#ffffff26", "black": "#a0a0a0",
      "red": "#ff8a8a", "green": "#6bf27e", "yellow": "#ffe14a", "blue": "#8ab4ff", "magenta": "#ff8cff",
      "cyan": "#4af2f2", "white": "#e6e6e6", "brightBlack": "#bdbdbd", "brightRed": "#ffb3b3",
      "brightGreen": "#a6ffb0", "brightYellow": "#fff08a", "brightBlue": "#b3cfff", "brightMagenta": "#ffb3ff",
      "brightCyan": "#a6ffff", "brightWhite": "#ffffff",
    ],
    "light": [
      "background": "#ffffff", "foreground": "#000000", "cursor": "#0037a6", "cursorAccent": "#ffffff",
      "selectionBackground": "#0037a640", "selectionInactiveBackground": "#0037a626", "black": "#000000",
      "red": "#b00000", "green": "#00661a", "yellow": "#6b5000", "blue": "#0037a6", "magenta": "#8a0080",
      "cyan": "#005c66", "white": "#474747", "brightBlack": "#2e2e2e", "brightRed": "#8c0000",
      "brightGreen": "#00521a", "brightYellow": "#574100", "brightBlue": "#002a80", "brightMagenta": "#6b0063",
      "brightCyan": "#00454d", "brightWhite": "#575757",
    ],
  ],
  "solarized": [
    "dark": [
      "background": "#002b36", "foreground": "#839496", "cursor": "#93a1a1", "cursorAccent": "#002b36",
      "selectionBackground": "#586e7599", "selectionInactiveBackground": "#586e754d", "black": "#073642",
      "red": "#dc322f", "green": "#859900", "yellow": "#b58900", "blue": "#268bd2", "magenta": "#d33682",
      "cyan": "#2aa198", "white": "#eee8d5", "brightBlack": "#002b36", "brightRed": "#cb4b16",
      "brightGreen": "#586e75", "brightYellow": "#657b83", "brightBlue": "#839496", "brightMagenta": "#6c71c4",
      "brightCyan": "#93a1a1", "brightWhite": "#fdf6e3",
    ],
    "light": [
      "background": "#fdf6e3", "foreground": "#586e75", "cursor": "#586e75", "cursorAccent": "#fdf6e3",
      "selectionBackground": "#93a1a199", "selectionInactiveBackground": "#93a1a14d", "black": "#073642",
      "red": "#dc322f", "green": "#859900", "yellow": "#b58900", "blue": "#268bd2", "magenta": "#d33682",
      "cyan": "#2aa198", "white": "#eee8d5", "brightBlack": "#002b36", "brightRed": "#cb4b16",
      "brightGreen": "#586e75", "brightYellow": "#657b83", "brightBlue": "#839496", "brightMagenta": "#6c71c4",
      "brightCyan": "#93a1a1", "brightWhite": "#fdf6e3",
    ],
  ],
]
