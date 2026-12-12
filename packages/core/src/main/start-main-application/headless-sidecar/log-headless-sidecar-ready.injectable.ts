/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import { afterApplicationIsLoadedInjectionToken } from "@freelensapp/application";
import { loggerInjectionToken } from "@freelensapp/logger";
import { getInjectable } from "@ogre-tools/injectable";
import isHeadlessSidecarInjectable from "./is-headless-sidecar.injectable";

const logHeadlessSidecarReadyInjectable = getInjectable({
  id: "log-headless-sidecar-ready",

  instantiate: (di) => ({
    run: () => {
      if (!di.inject(isHeadlessSidecarInjectable)) {
        return;
      }

      di.inject(loggerInjectionToken).info("[SIDECAR]: headless sidecar is ready");
    },
  }),

  injectionToken: afterApplicationIsLoadedInjectionToken,
});

export default logHeadlessSidecarReadyInjectable;
