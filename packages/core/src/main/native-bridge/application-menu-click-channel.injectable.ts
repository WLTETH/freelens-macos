/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import { getInjectable } from "@ogre-tools/injectable";
import applicationMenuItemCompositeInjectable from "../../features/application-menu/main/application-menu-item-composite.injectable";
import { nativeBridgeChannelInjectionToken } from "./native-bridge-channel-injection-token";
import { findClickableMenuItem, menuItemIdOf } from "./native-menus";

import type { BaseWindow, KeyboardEvent, MenuItem } from "electron";

/**
 * Runs the action of an item of the application menu. The payload is
 * `{ "id": <the id of an "action" item> }`. The item gets no Electron menu
 * item, window or keyboard event: the native app has none of them.
 */
const applicationMenuClickChannelInjectable = getInjectable({
  id: "native-bridge-application-menu-click-channel",

  instantiate: (di) => {
    const composite = di.inject(applicationMenuItemCompositeInjectable);

    return {
      id: "application-menu:click",
      request: (payload: unknown) => {
        const id = menuItemIdOf(payload);
        const item = findClickableMenuItem(composite.get(), id);

        if (!item) {
          throw new Error(`No application menu item "${id}"`);
        }

        item.onClick(undefined as unknown as MenuItem, undefined as BaseWindow | undefined, {} as KeyboardEvent);

        return null;
      },
    };
  },

  injectionToken: nativeBridgeChannelInjectionToken,
});

export default applicationMenuClickChannelInjectable;
