/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import { getInjectionToken } from "@ogre-tools/injectable";

import type { FrameToNativeMessage, NativeToFrameMessage } from "./native-messages";

/** The native app, as a frame context of the extension host sees it. */
export interface NativeApp {
  send(message: FrameToNativeMessage): void;
  /** Calls `listener` with each message of the app from now on. */
  listen(listener: (message: NativeToFrameMessage) => void): () => void;
}

export const nativeAppInjectionToken = getInjectionToken<NativeApp>({
  id: "extension-host-native-app",
});
