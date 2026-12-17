/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import { getInjectable } from "@ogre-tools/injectable";
import trayMenuItemsInjectable from "../tray/tray-menu-item/tray-menu-items.injectable";
import { nativeBridgeChannelInjectionToken } from "./native-bridge-channel-injection-token";
import { menuItemIdOf } from "./native-menus";

/**
 * Runs the action of an item of the tray menu. The payload is
 * `{ "id": <the id of the item> }`. A hidden or disabled item does nothing,
 * as in the Electron tray.
 */
const trayMenuClickChannelInjectable = getInjectable({
  id: "native-bridge-tray-menu-click-channel",

  instantiate: (di) => {
    const trayMenuItems = di.inject(trayMenuItemsInjectable);

    return {
      id: "tray-menu:click",
      request: async (payload: unknown) => {
        const id = menuItemIdOf(payload);
        const item = trayMenuItems.get().find((candidate) => candidate.id === id);

        if (!item) {
          throw new Error(`No tray menu item "${id}"`);
        }

        if (item.enabled.get()) {
          await item.click?.();
        }

        return null;
      },
    };
  },

  injectionToken: nativeBridgeChannelInjectionToken,
});

export default trayMenuClickChannelInjectable;
