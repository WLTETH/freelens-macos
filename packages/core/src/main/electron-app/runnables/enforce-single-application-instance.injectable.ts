/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Copyright (c) OpenLens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import { beforeElectronIsReadyInjectionToken } from "@freelensapp/application-for-electron-main";
import { loggerInjectionToken } from "@freelensapp/logger";
import { getInjectable } from "@ogre-tools/injectable";
import { sidecarAlreadyRunningExitCode } from "../../native-bridge/sidecar-exit-codes";
import isHeadlessSidecarInjectable from "../../start-main-application/headless-sidecar/is-headless-sidecar.injectable";
import electronAppInjectable from "../electron-app.injectable";
import forceAppExitInjectable from "../features/force-app-exit.injectable";
import requestSingleInstanceLockInjectable from "../features/request-single-instance-lock.injectable";

const enforceSingleApplicationInstanceInjectable = getInjectable({
  id: "enforce-single-application-instance",

  instantiate: (di) => ({
    run: () => {
      const requestSingleInstanceLock = di.inject(requestSingleInstanceLockInjectable);
      const forceAppExit = di.inject(forceAppExitInjectable);

      if (requestSingleInstanceLock()) {
        return undefined;
      }

      if (di.inject(isHeadlessSidecarInjectable)) {
        // The sidecar shares the data directory of the Electron app. A code of
        // its own tells the native app not to start the sidecar again.
        di.inject(loggerInjectionToken).warn("[SIDECAR]: another Freelens uses the data directory, exiting");
        di.inject(electronAppInjectable).exit(sidecarAlreadyRunningExitCode);
      } else {
        forceAppExit();
      }

      return undefined;
    },
  }),

  injectionToken: beforeElectronIsReadyInjectionToken,
});

export default enforceSingleApplicationInstanceInjectable;
