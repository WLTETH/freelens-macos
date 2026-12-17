/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import type { Dialog } from "electron";

/**
 * Returns the dialog module with its file dialogs preceded by `focus`.
 *
 * The headless sidecar is an accessory app that is not active while the native
 * app is in front, so macOS opens its file dialogs behind the window the user
 * works in. Taking the focus first brings the dialog to the front.
 */
export function focusBeforeDialogs(dialog: Dialog, focus: () => void): Dialog {
  return new Proxy(dialog, {
    get(target, property, receiver) {
      const value = Reflect.get(target, property, receiver);

      if (!fileDialogs.has(property) || typeof value !== "function") {
        return value;
      }

      return (...args: unknown[]) => {
        focus();

        return value.apply(target, args);
      };
    },
  });
}

const fileDialogs = new Set<PropertyKey>([
  "showOpenDialog",
  "showOpenDialogSync",
  "showSaveDialog",
  "showSaveDialogSync",
]);
