/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import { beforeAnythingInjectionToken } from "@freelensapp/application-for-electron-main";
import { getInjectable } from "@ogre-tools/injectable";
import ipcMainInjectionToken from "../../common/ipc/ipc-main-injection-token";
import isHeadlessSidecarInjectable from "../start-main-application/headless-sidecar/is-headless-sidecar.injectable";
import ipcMainInvokeHandlersInjectable from "./ipc-main-invoke-handlers.injectable";

/**
 * Records every handler of `ipcMain.handle` in the headless sidecar, so that
 * the native app can call the request channels that are not typed channels of
 * the DI container, such as `cluster:shell-api`. It runs before anything
 * else, so before any handler is registered.
 */
const recordIpcMainInvokeHandlersInjectable = getInjectable({
  id: "record-ipc-main-invoke-handlers",

  instantiate: (di) => ({
    run: () => {
      if (!di.inject(isHeadlessSidecarInjectable)) {
        return undefined;
      }

      const ipcMain = di.inject(ipcMainInjectionToken);
      const handlers = di.inject(ipcMainInvokeHandlersInjectable);
      const handle = ipcMain.handle.bind(ipcMain);
      const removeHandler = ipcMain.removeHandler.bind(ipcMain);

      ipcMain.handle = (channel, listener) => {
        // Electron throws for a second handler of a channel: record nothing then.
        handle(channel, listener);
        handlers.set(channel, listener);
      };

      ipcMain.removeHandler = (channel) => {
        removeHandler(channel);
        handlers.delete(channel);
      };

      return undefined;
    },
  }),

  injectionToken: beforeAnythingInjectionToken,
});

export default recordIpcMainInvokeHandlersInjectable;
