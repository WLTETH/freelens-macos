/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import type { ExtensionHostEnvironment } from "@freelensapp/core/extension-host/protocol";

// The build puts these in place of `process` and `Buffer` in the modules of
// the bundle. They are not globals of the page, so an extension does not find
// them there.

export const process = {
  platform: "",
  arch: "",
  resourcesPath: "",
  env: {} as Record<string, string>,
  argv: [] as string[],
  isMainFrame: false,
  cwd: () => "",
};

/** Fills `process` with what the sidecar says. Call it before the core loads. */
export function setProcess({ cwd, ...environment }: ExtensionHostEnvironment, isMainFrame: boolean): void {
  Object.assign(process, environment, { isMainFrame, cwd: () => cwd });
}

/** The part of the `Buffer` of Node that the modules of the bundle use: UTF-8 and base64. */
export class Buffer extends Uint8Array<ArrayBuffer> {
  static override from(value: any, encoding?: any, length?: any): Buffer {
    if (typeof value !== "string") {
      return value instanceof ArrayBuffer ? new Buffer(value, encoding, length) : new Buffer(value);
    }

    switch (encoding ?? "utf-8") {
      case "utf8":
      case "utf-8":
        return Buffer.from(new TextEncoder().encode(value));
      case "base64":
        // Node takes the URL alphabet too, and skips what is not base64.
        return Buffer.from(
          Uint8Array.from(
            atob(
              value
                .replace(/=.*$/s, "")
                .replaceAll("-", "+")
                .replaceAll("_", "/")
                .replace(/[^A-Za-z0-9+/]/g, ""),
            ),
            (character) => character.charCodeAt(0),
          ),
        );
      default:
        throw new Error(`There is no encoding "${encoding}" in the extension host`);
    }
  }

  static isBuffer(value: unknown): value is Buffer {
    return value instanceof Buffer;
  }

  override toString(encoding = "utf-8"): string {
    switch (encoding) {
      case "utf8":
      case "utf-8":
        return new TextDecoder("utf-8", { ignoreBOM: true }).decode(this);
      case "base64": {
        let binary = "";

        for (let start = 0; start < this.length; start += 0x8000) {
          binary += String.fromCharCode(...this.subarray(start, start + 0x8000));
        }

        return btoa(binary);
      }
      default:
        throw new Error(`There is no encoding "${encoding}" in the extension host`);
    }
  }
}
