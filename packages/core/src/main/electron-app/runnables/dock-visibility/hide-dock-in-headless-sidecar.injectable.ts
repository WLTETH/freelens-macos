/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import { onLoadOfApplicationInjectionToken } from "@freelensapp/application";
import { getInjectable } from "@ogre-tools/injectable";
import isHeadlessSidecarInjectable from "../../../start-main-application/headless-sidecar/is-headless-sidecar.injectable";
import electronAppInjectable from "../../electron-app.injectable";

// The headless sidecar has no window, so it has no Dock icon and, as an
// accessory application, no application menu in the menu bar either. The
// native app shows both.
const hideDockInHeadlessSidecarInjectable = getInjectable({
  id: "hide-dock-in-headless-sidecar",

  instantiate: (di) => ({
    run: () => {
      if (!di.inject(isHeadlessSidecarInjectable)) {
        return;
      }

      const app = di.inject(electronAppInjectable);

      app.setActivationPolicy?.("accessory");
      app.dock?.hide();
    },
  }),

  injectionToken: onLoadOfApplicationInjectionToken,
});

export default hideDockInHeadlessSidecarInjectable;
