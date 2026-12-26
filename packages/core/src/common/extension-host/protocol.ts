/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

// The channels between a frame context of the extension host and the headless
// sidecar of the native macOS app. The app relays them on the control channel
// and does not read the values: they are texts of `encodeStructuredClone`.
// `packages/core/src/main/native-bridge/README.md` describes each channel.

/** A frame context: `rootFrameId`, or the id of the cluster it belongs to. */
export type ExtensionHostFrameId = string;

export const rootFrameId: ExtensionHostFrameId = "root";

/** The custom scheme of the documents of the frame contexts. */
export const extensionHostScheme = "freelens-app";

export const extensionHostChannels = {
  open: "extension-host:open",
  close: "extension-host:close",
  post: "extension-host:post",
  invoke: "extension-host:invoke",
  sync: "extension-host:sync",
  part: "extension-host:part",
  takePart: "extension-host:take-part",
  messages: "extension-host:messages",
  readFile: "extension-host:read-file",
} as const;

/**
 * A value of `encodeStructuredClone`: its text, or, when the text is longer
 * than `maxPartLength`, the id and the number of the parts that carry it.
 */
export type ExtensionHostValue = { text: string } | { parts: string; count: number };

/** Starts or stops to listen to a channel, or sends to it. */
export interface ExtensionHostPost {
  /** Counts up from 1 in a frame. A number that main has seen is skipped. */
  seq: number;
  kind: "listen" | "unlisten" | "send";
  channel: string;
  /** The list of arguments, for `send`. */
  args?: ExtensionHostValue;
}

/** Answer of `open`: what the renderer reads from `process` in Electron. */
export interface ExtensionHostEnvironment {
  platform: string;
  arch: string;
  resourcesPath: string;
  cwd: string;
  env: Record<string, string>;
}

/** Answer of `invoke` and `sync`: the value, or the text of the error. */
export type ExtensionHostAnswer = { value: ExtensionHostValue } | { error: string };

/** An event of `messages`: a message of main to one frame. */
export interface ExtensionHostMessage {
  frame: ExtensionHostFrameId;
  channel: string;
  /** The list of arguments. */
  args: ExtensionHostValue;
}

/** Answer of `readFile`: a range of a file, or a status with no data. */
export interface ExtensionHostFile {
  status: number;
  contentType?: string;
  /** The size of the whole file in bytes. */
  size: number;
  /** The bytes from the requested offset on, as base64. */
  data: string;
}

/**
 * The longest text in one frame of the control channel, in UTF-16 units. A
 * frame has at most 16 MiB, and JSON writes a unit with at most six bytes.
 */
export const maxPartLength = 2 * 1024 * 1024;

const isHighSurrogate = (unit: number) => unit >= 0xd800 && unit <= 0xdbff;

/** Splits a text into parts that each fit, and never inside a surrogate pair. */
export function splitIntoParts(text: string, maxLength = maxPartLength): string[] {
  const parts: string[] = [];

  for (let start = 0; start < text.length; ) {
    let end = Math.min(start + maxLength, text.length);

    if (end < text.length && end - start > 1 && isHighSurrogate(text.charCodeAt(end - 1))) {
      end -= 1;
    }

    parts.push(text.slice(start, end));
    start = end;
  }

  return parts;
}

/**
 * The segments of the path of a document or an asset of a frame context, or
 * undefined for another scheme and for a path that is not a plain one.
 */
export function toHostFileSegments(url: string): string[] | undefined {
  try {
    const { protocol, pathname } = new URL(url);
    const segments = pathname.split("/").filter(Boolean).map(decodeURIComponent);

    return protocol === `${extensionHostScheme}:` &&
      segments.every((segment) => segment !== "." && segment !== ".." && !/[\\/\0]/.test(segment))
      ? segments
      : undefined;
  } catch {
    return undefined;
  }
}
