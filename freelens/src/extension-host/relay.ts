/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

// Runs in a content world of its own in the main frame of a frame context, as
// a user script at the start of the document. The message handler of the
// native app exists in that world only, so nothing in the page can reach it:
// the page gets one `MessagePort`, and only the first script that asks, which
// is the entry of the host, before any extension runs.
//
// It is built to a classic script of its own, so it imports nothing.

declare global {
  /** Called by the native app with each message, in the content world of the relay. */
  var receiveFromNativeApp: ((message: string) => void) | undefined;
  var webkit: { messageHandlers: { extensionHost: { postMessage(message: string): unknown } } };
}

const onMessage = (event: MessageEvent) => {
  if (event.source !== window || event.origin !== location.origin || event.data !== "extension-host:connect") {
    return;
  }

  window.removeEventListener("message", onMessage);

  const { port1, port2 } = new MessageChannel();

  port1.onmessage = ({ data }) => {
    if (typeof data === "string") {
      webkit.messageHandlers.extensionHost.postMessage(data);
    }
  };
  globalThis.receiveFromNativeApp = (message) => port1.postMessage(message);
  window.postMessage("extension-host:port", location.origin, [port2]);
};

window.addEventListener("message", onMessage);

export {};
