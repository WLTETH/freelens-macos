/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Copyright (c) OpenLens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import { loggerInjectionToken } from "@freelensapp/logger";
import { getInjectable } from "@ogre-tools/injectable";
import isHeadlessSidecarInjectable from "../../start-main-application/headless-sidecar/is-headless-sidecar.injectable";
import electronDialogInjectable from "./electron-dialog.injectable";

const showErrorPopupInjectable = getInjectable({
  id: "show-error-popup",

  instantiate: (di) => {
    const dialog = di.inject(electronDialogInjectable);
    const isHeadlessSidecar = di.inject(isHeadlessSidecarInjectable);
    const logger = di.inject(loggerInjectionToken);

    return (heading: string, message: string) => {
      // The error box is modal and blocks the main process until someone
      // closes it. The headless sidecar shows no window, so it logs instead.
      if (isHeadlessSidecar) {
        logger.error(`${heading}: ${message}`);

        return;
      }

      dialog.showErrorBox(heading, message);
    };
  },
});

export default showErrorPopupInjectable;
