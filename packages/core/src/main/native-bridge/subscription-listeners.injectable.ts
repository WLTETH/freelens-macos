/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import { getInjectable } from "@ogre-tools/injectable";

export type IpcListener = (...args: any[]) => void;

/**
 * The `ipcMain.on` listeners that forward broadcasts to the native app. A
 * message from the app or from a frame of the extension host skips them, or
 * it would come back.
 */
const subscriptionListenersInjectable = getInjectable({
  id: "native-bridge-subscription-listeners",
  instantiate: () => new WeakSet<IpcListener>(),
});

export default subscriptionListenersInjectable;
