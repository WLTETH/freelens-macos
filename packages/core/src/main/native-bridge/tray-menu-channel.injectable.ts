/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import { getInjectable } from "@ogre-tools/injectable";
import { reaction } from "mobx";
import trayMenuItemsInjectable from "../tray/tray-menu-item/tray-menu-items.injectable";
import { nativeBridgeChannelInjectionToken } from "./native-bridge-channel-injection-token";
import { toNativeTrayMenuItem } from "./native-menus";

/**
 * The items of the tray menu, with the items that extensions add, as a flat
 * list in their order: all of them when the subscription starts, and again
 * on each change, as `reactive-tray-menu-items` gives them to the tray.
 */
const trayMenuChannelInjectable = getInjectable({
  id: "native-bridge-tray-menu-channel",

  instantiate: (di) => {
    const trayMenuItems = di.inject(trayMenuItemsInjectable);

    return {
      id: "tray-menu",
      subscribe: (emit: (payload: unknown) => void) =>
        reaction(() => trayMenuItems.get().map(toNativeTrayMenuItem), emit, { fireImmediately: true }),
    };
  },

  injectionToken: nativeBridgeChannelInjectionToken,
});

export default trayMenuChannelInjectable;
