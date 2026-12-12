/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import { beforeElectronIsReadyInjectionToken } from "@freelensapp/application-for-electron-main";
import { loggerInjectionToken } from "@freelensapp/logger";
import { getInjectable } from "@ogre-tools/injectable";
import electronAppInjectable from "../../electron-app/electron-app.injectable";
import isHeadlessSidecarInjectable from "./is-headless-sidecar.injectable";

// Without a listener, Electron shows an uncaught exception in main as a modal
// error box, which blocks the headless sidecar until someone closes it. The
// sidecar logs the error and exits instead, so that the native app sees it
// crash and can start it again.
const exitOnUncaughtExceptionInHeadlessSidecarInjectable = getInjectable({
  id: "exit-on-uncaught-exception-in-headless-sidecar",

  instantiate: (di) => ({
    run: () => {
      if (!di.inject(isHeadlessSidecarInjectable)) {
        return undefined;
      }

      const logger = di.inject(loggerInjectionToken);
      const app = di.inject(electronAppInjectable);

      process.on("uncaughtException", (error) => {
        logger.error("[SIDECAR]: uncaught exception, exiting", error);
        // A non-zero code, unlike forceAppExit, so that the native app sees
        // a crash rather than a normal stop.
        app.exit(1);
      });

      return undefined;
    },
  }),

  injectionToken: beforeElectronIsReadyInjectionToken,
});

export default exitOnUncaughtExceptionInHeadlessSidecarInjectable;
