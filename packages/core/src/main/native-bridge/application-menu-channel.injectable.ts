/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import { getInjectable } from "@ogre-tools/injectable";
import { reaction } from "mobx";
import applicationMenuItemCompositeInjectable from "../../features/application-menu/main/application-menu-item-composite.injectable";
import { nativeBridgeChannelInjectionToken } from "./native-bridge-channel-injection-token";
import { toNativeApplicationMenu } from "./native-menus";

/**
 * The application menu, with the items that extensions add: all of it when
 * the subscription starts, and again on each change, at most every 100 ms,
 * as `application-menu-reactivity` builds the Electron menu.
 */
const applicationMenuChannelInjectable = getInjectable({
  id: "native-bridge-application-menu-channel",

  instantiate: (di) => {
    const composite = di.inject(applicationMenuItemCompositeInjectable);

    return {
      id: "application-menu",
      subscribe: (emit: (payload: unknown) => void) =>
        reaction(() => toNativeApplicationMenu(composite.get()), emit, { fireImmediately: true, delay: 100 }),
    };
  },

  injectionToken: nativeBridgeChannelInjectionToken,
});

export default applicationMenuChannelInjectable;
