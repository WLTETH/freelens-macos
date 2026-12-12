/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import { getInjectionToken } from "@ogre-tools/injectable";

import type { JsonValue } from "./protocol";

/**
 * A channel that only the native app uses, for something that the Electron
 * app does in main without a channel: the catalog, the application menu and
 * the tray. A channel of this token wins over a request or message channel of
 * the same name.
 */
export interface NativeBridgeChannel {
  id: string;
  /** Answers a `request` frame. */
  request?: (payload: JsonValue) => unknown;
  /**
   * Starts to send values to `emit` for a `subscribe` frame, and returns the
   * function that stops it.
   */
  subscribe?: (emit: (payload: unknown) => void) => () => void;
}

export const nativeBridgeChannelInjectionToken = getInjectionToken<NativeBridgeChannel>({
  id: "native-bridge-channel",
});
