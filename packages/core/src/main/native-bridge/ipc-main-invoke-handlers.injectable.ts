/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import { getInjectable } from "@ogre-tools/injectable";

import type { IpcMainInvokeEvent } from "electron";

export type IpcMainInvokeHandler = (event: IpcMainInvokeEvent, ...args: any[]) => unknown;

/**
 * The handlers of `ipcMain.handle`, by channel. Electron gives no way to call
 * them, so the headless sidecar records them as they are registered (see
 * `record-ipc-main-invoke-handlers.injectable.ts`), and the control channel
 * calls them for the native app.
 */
const ipcMainInvokeHandlersInjectable = getInjectable({
  id: "ipc-main-invoke-handlers",
  instantiate: () => new Map<string, IpcMainInvokeHandler>(),
});

export default ipcMainInvokeHandlersInjectable;
