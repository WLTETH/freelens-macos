/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Copyright (c) OpenLens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import { onLoadOfApplicationInjectionToken } from "@freelensapp/application";
import { getInjectable } from "@ogre-tools/injectable";
import { reaction } from "mobx";
import setLoginItemSettingsInjectable from "../../../main/electron-app/features/set-login-item-settings.injectable";
import isHeadlessSidecarInjectable from "../../../main/start-main-application/headless-sidecar/is-headless-sidecar.injectable";
import userPreferencesStateInjectable from "../common/state.injectable";

const setupSyncOpenAtLoginWithOsInjectable = getInjectable({
  id: "setup-sync-open-at-login-with-os",
  instantiate: (di) => ({
    run: () => {
      // The native app owns "open at login" for the headless sidecar, which
      // must not register its own binary as a login item.
      if (di.inject(isHeadlessSidecarInjectable)) {
        return;
      }

      const setLoginItemSettings = di.inject(setLoginItemSettingsInjectable);
      const state = di.inject(userPreferencesStateInjectable);

      reaction(
        () => state.openAtLogin,
        (openAtLogin) => {
          setLoginItemSettings({
            openAtLogin,
            args: ["--hidden"],
          });
        },
        {
          fireImmediately: true,
        },
      );
    },
  }),
  injectionToken: onLoadOfApplicationInjectionToken,
});

export default setupSyncOpenAtLoginWithOsInjectable;
