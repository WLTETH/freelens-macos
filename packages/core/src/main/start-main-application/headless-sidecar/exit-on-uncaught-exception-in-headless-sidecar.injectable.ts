/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import { writeSync } from "node:fs";
import { beforeElectronIsReadyInjectionToken } from "@freelensapp/application-for-electron-main";
import { loggerInjectionToken } from "@freelensapp/logger";
import { getInjectable } from "@ogre-tools/injectable";
import electronAppInjectable from "../../electron-app/electron-app.injectable";
import stopShellSessionsInjectable from "../../native-bridge/stop-shell-sessions.injectable";
import isHeadlessSidecarInjectable from "./is-headless-sidecar.injectable";

// Without a listener, Electron shows an uncaught exception in main as a modal
// error box, which blocks the headless sidecar until someone closes it. The
// sidecar logs the error and exits instead, so that the native app sees it
// crash and can start it again. The logger writes asynchronously, so the
// line that the native app reads from standard error is written synchronously
// before the exit, and the shells of the terminal, which left the process
// group of the sidecar, are stopped too.
const exitOnUncaughtExceptionInHeadlessSidecarInjectable = getInjectable({
  id: "exit-on-uncaught-exception-in-headless-sidecar",

  instantiate: (di) => ({
    run: () => {
      if (!di.inject(isHeadlessSidecarInjectable)) {
        return undefined;
      }

      const logger = di.inject(loggerInjectionToken);
      const app = di.inject(electronAppInjectable);
      const stopShellSessions = di.inject(stopShellSessionsInjectable);

      process.on("uncaughtException", (error) => {
        logger.error("[SIDECAR]: uncaught exception, exiting", error);

        try {
          writeSync(2, `[SIDECAR]: uncaught exception, exiting: ${error?.stack ?? String(error)}\n`);
        } catch {
          // Standard error is closed: the logger line is all there is.
        }

        stopShellSessions();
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
