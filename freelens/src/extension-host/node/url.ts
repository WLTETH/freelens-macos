/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

export const pathToFileURL = (path: string): URL =>
  new URL(`file://${path.split("/").map(encodeURIComponent).join("/")}`);

export default {
  pathToFileURL,
  /** For the address of a terminal. The terminals are in the native app. */
  format: (): never => {
    throw new Error("The extension host opens no terminal");
  },
};
