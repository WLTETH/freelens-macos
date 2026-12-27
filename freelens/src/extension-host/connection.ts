/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import {
  extensionHostVersion,
  type FrameTransportMessage,
  type NativeResponse,
  type NativeTransportMessage,
  type RequestHeader,
  syncRequestPath,
} from "@freelensapp/core/extension-host/protocol";

import type { FrameToNativeMessage, NativeApp, NativeToFrameMessage } from "@freelensapp/core/extension-host";
import type { ExtensionHostMessage } from "@freelensapp/core/extension-host/protocol";

/** The connection of a frame context to the native app, and through it to the sidecar. */
export interface Connection extends NativeApp {
  readonly requestHeader: RequestHeader;
  /** Sends a request on a channel of `extensionHostChannels`. */
  request(channel: string, payload: unknown): Promise<unknown>;
  /** The same, and blocks the page until the answer is there. */
  requestSync(channel: string, payload: unknown): unknown;
  /** Calls `listener` with each message of main, in order. */
  onEvent(listener: (message: ExtensionHostMessage) => void): void;
}

/** Asks the relay for the port, which it gives once. */
export const requestPort = () =>
  new Promise<MessagePort>((resolve) => {
    const onMessage = (event: MessageEvent) => {
      if (event.source === window && event.origin === location.origin && event.data === "extension-host:port") {
        window.removeEventListener("message", onMessage);
        resolve(event.ports[0]);
      }
    };

    window.addEventListener("message", onMessage);
    window.postMessage("extension-host:connect", location.origin);
  });

const toPayload = (response: NativeResponse) => {
  if (!response.ok) {
    throw new Error(response.error.message);
  }

  return response.payload;
};

/** Greets the native app, and resolves with its answer. */
export function connect(port: MessagePort): Promise<Connection> {
  const pending = new Map<string, { resolve(payload: unknown): void; reject(error: unknown): void }>();
  const listeners = new Set<(message: NativeToFrameMessage) => void>();
  // What comes before somebody listens waits.
  const early: NativeToFrameMessage[] = [];
  let onEvent: ((message: ExtensionHostMessage) => void) | undefined;
  let lastId = 0;

  const post = (message: FrameTransportMessage | FrameToNativeMessage) => port.postMessage(JSON.stringify(message));

  const connectionFor = (requestHeader: RequestHeader): Connection => ({
    requestHeader,
    send: post,

    listen: (listener) => {
      listeners.add(listener);
      early.splice(0).forEach(listener);

      return () => listeners.delete(listener);
    },

    request: (channel, payload) =>
      new Promise((resolve, reject) => {
        const id = String(++lastId);

        pending.set(id, { resolve, reject });
        post({ type: "request", id, channel, payload });
      }),

    requestSync: (channel, payload) => {
      const request = new XMLHttpRequest();

      request.open("POST", syncRequestPath, false);
      request.setRequestHeader(requestHeader.name, requestHeader.value);
      request.send(JSON.stringify({ channel, payload }));

      if (request.status !== 200) {
        throw new Error(`The native app answered ${request.status} to "${channel}"`);
      }

      return toPayload(JSON.parse(request.responseText));
    },

    onEvent: (listener) => {
      onEvent = listener;
    },
  });

  return new Promise((resolve, reject) => {
    port.onmessage = ({ data }) => {
      const message = JSON.parse(data) as NativeTransportMessage | NativeToFrameMessage;

      switch (message.type) {
        case "start":
          if (message.version === extensionHostVersion) {
            resolve(connectionFor(message.requestHeader));
          } else {
            reject(new Error(`The native app has version ${message.version}, not ${extensionHostVersion}`));
          }
          break;
        case "response": {
          const request = pending.get(message.id);

          pending.delete(message.id);

          if (message.ok) {
            request?.resolve(message.payload);
          } else {
            request?.reject(new Error(message.error.message));
          }
          break;
        }
        case "event":
          onEvent?.(message.payload);
          break;
        default:
          if (listeners.size === 0) {
            early.push(message);
          }
          listeners.forEach((listener) => listener(message));
      }
    };
    post({ type: "hello", version: extensionHostVersion });
  });
}
