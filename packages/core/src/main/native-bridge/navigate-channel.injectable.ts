/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import { getInjectable } from "@ogre-tools/injectable";
import { nativeBridgeChannelInjectionToken } from "./native-bridge-channel-injection-token";
import sentMessageTapInjectable from "./sent-message-tap.injectable";

/**
 * The id under which the headless `navigate` hands a navigation to the tap.
 * It is not a channel of the sidecar: the app subscribes to `navigate`.
 */
export const navigationTapChannelId = "native-bridge:navigate";

/** A navigation of the sidecar, such as the one of a menu item or an extension. */
export interface NativeNavigation {
  /** The path of the page, such as `/catalog` or `/preferences`. */
  url: string;
}

/**
 * Sends each navigation that the headless sidecar gets to the native app,
 * which has the window and the history. The event is `{ "url": "<path>" }`.
 */
const navigateChannelInjectable = getInjectable({
  id: "native-bridge-navigate-channel",

  instantiate: (di) => {
    const tap = di.inject(sentMessageTapInjectable);

    return {
      id: "navigate",
      subscribe: (emit: (payload: unknown) => void) => tap.listen(navigationTapChannelId, emit),
    };
  },

  injectionToken: nativeBridgeChannelInjectionToken,
});

export default navigateChannelInjectable;
