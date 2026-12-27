/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import { createBrowserHistory, type History } from "@freelensapp/routing";
import { decodeStructuredClone, encodeStructuredClone } from "../../common/extension-host/structured-clone-json";

import type { NativeApp } from "./native-app-injection-token";
import type { NativeToFrameMessage } from "./native-messages";

export type RouteMessage = Extract<NativeToFrameMessage, { type: "route" }>;

export interface RouteMirror {
  /** The history of the host: a navigation goes to the native app too. */
  history: History;
  /** Applies a route of the native app to the frame. */
  apply(message: RouteMessage): void;
}

const currentUrl = () => `${location.pathname}${location.search}${location.hash}`;

/**
 * Keeps the history of the frame and the route of the native app the same, so
 * that `window.location` and `popstate` work as in the Electron app.
 *
 * A navigation in the frame applies at once, as extensions expect, and the
 * native app hears of it. Its answer, the same route, changes nothing.
 */
export function createRouteMirror(nativeApp: NativeApp): RouteMirror {
  const history = createBrowserHistory();

  const send = (action: "push" | "replace", state: unknown) =>
    nativeApp.send({
      type: "navigate",
      action,
      url: currentUrl(),
      state: state === undefined || state === null ? null : encodeStructuredClone(state),
    });
  const go = (delta: number) => nativeApp.send({ type: "go", delta });

  // An extension can move in `window.history` itself. An event that `apply`
  // dispatches is not trusted.
  window.addEventListener("popstate", (event) => {
    if (event.isTrusted) {
      send("replace", window.history.state?.usr);
    }
  });

  return {
    history: {
      get action() {
        return history.action;
      },
      get location() {
        return history.location;
      },
      createHref: history.createHref,
      listen: history.listen,
      push: (to, state) => {
        history.push(to, state);
        send("push", state);
      },
      replace: (to, state) => {
        history.replace(to, state);
        send("replace", state);
      },
      go,
      back: () => go(-1),
      forward: () => go(1),
    },

    apply: ({ action, url, state: text }) => {
      const state = text === null ? null : decodeStructuredClone(text);

      if (action === "pop") {
        window.history.replaceState({ ...window.history.state, usr: state, key: crypto.randomUUID() }, "", url);
        window.dispatchEvent(new PopStateEvent("popstate", { state: window.history.state }));
      } else if (url !== currentUrl()) {
        history[action](url, state);
      }
    },
  };
}
