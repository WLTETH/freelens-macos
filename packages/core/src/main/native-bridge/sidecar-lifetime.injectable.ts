/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import { beforeElectronIsReadyInjectionToken } from "@freelensapp/application-for-electron-main";
import { loggerInjectionToken } from "@freelensapp/logger";
import { getInjectable } from "@ogre-tools/injectable";
import electronAppInjectable from "../electron-app/electron-app.injectable";
import isHeadlessSidecarInjectable from "../start-main-application/headless-sidecar/is-headless-sidecar.injectable";
import stopShellSessionsInjectable from "./stop-shell-sessions.injectable";

/** How often the sidecar checks that the native app still runs. */
export const parentCheckInterval = 1000;

/**
 * How long the sidecar waits for a normal quit before it exits anyway. The
 * native app sends SIGKILL 5 seconds after SIGTERM.
 */
export const forcedExitDelay = 4000;

/**
 * Ends the headless sidecar with the native app:
 *
 * - on every quit. Electron handles SIGTERM, SIGINT and SIGHUP itself and
 *   quits for them, and its handlers replace any `process.on` listener for
 *   these signals, so the quit is the hook that sees the signals of the native
 *   app too;
 * - when the native app is gone, killed outright, so that the sidecar is
 *   orphaned and its parent process changes. Then the sidecar quits itself.
 *
 * In both cases it stops the shells of the terminal, which left the process
 * group of the sidecar, and exits after `forcedExitDelay` if the quit hangs.
 */
const sidecarLifetimeInjectable = getInjectable({
  id: "sidecar-lifetime",

  instantiate: (di) => ({
    run: () => {
      if (!di.inject(isHeadlessSidecarInjectable)) {
        return undefined;
      }

      const app = di.inject(electronAppInjectable);
      const logger = di.inject(loggerInjectionToken);
      const stopShellSessions = di.inject(stopShellSessionsInjectable);
      let stopping = false;

      const stop = (reason: string) => {
        if (stopping) {
          return;
        }

        stopping = true;
        logger.info(`[SIDECAR]: stopping, ${reason}`);
        stopShellSessions();
        setTimeout(() => app.exit(0), forcedExitDelay).unref();
      };

      app.on("before-quit", () => stop("the application quits"));

      const quitWithoutParent = () => {
        // A quit in progress already stopped the shells and set the exit.
        if (stopping) {
          return;
        }

        stop("the native app is gone");
        app.quit();
      };

      const parent = process.ppid;

      // A parent of 1 means that the native app died before this check ran.
      if (parent === 1) {
        quitWithoutParent();
      } else {
        const timer = setInterval(() => {
          if (process.ppid !== parent) {
            clearInterval(timer);
            quitWithoutParent();
          }
        }, parentCheckInterval);

        timer.unref();
      }

      return undefined;
    },
  }),

  injectionToken: beforeElectronIsReadyInjectionToken,
});

export default sidecarLifetimeInjectable;
