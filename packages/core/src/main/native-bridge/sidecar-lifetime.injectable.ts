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

const stopSignals = ["SIGTERM", "SIGINT", "SIGHUP"] as const;

/**
 * Ends the headless sidecar with the native app:
 *
 * - on SIGTERM, SIGINT or SIGHUP, which the native app sends to stop it;
 * - when the native app is gone, killed outright, so that the sidecar is
 *   orphaned and its parent process changes.
 *
 * In both cases it stops the shells of the terminal first, which left the
 * process group of the sidecar, then quits as the Electron app does, and
 * exits after `forcedExitDelay` if the quit hangs.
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
        app.quit();
      };

      for (const signal of stopSignals) {
        process.on(signal, () => stop(`received ${signal}`));
      }

      const parent = process.ppid;

      // A parent of 1 means that the native app died before this check ran.
      if (parent === 1) {
        stop("the native app is gone");
      } else {
        const timer = setInterval(() => {
          if (process.ppid !== parent) {
            clearInterval(timer);
            stop("the native app is gone");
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
