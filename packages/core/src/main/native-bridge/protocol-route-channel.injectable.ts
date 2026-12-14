/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import { getInjectable } from "@ogre-tools/injectable";
import lensProtocolRouterMainInjectable from "../protocol-handler/lens-protocol-router-main/lens-protocol-router-main.injectable";
import { nativeBridgeChannelInjectionToken } from "./native-bridge-channel-injection-token";

/**
 * Routes a `freelens://` link that the native app got, as `open-url` does in
 * the Electron app. The native app answers the `freelens://app/` links itself
 * and sends the `freelens://extension/` links here, for the protocol handlers
 * that extensions register in main.
 *
 * The sidecar reports the result on the `protocol-handler:extension` and
 * `protocol-handler:invalid` broadcasts. The native app is the renderer that
 * listens to them, so the router sends them at once.
 */
const protocolRouteChannelInjectable = getInjectable({
  id: "native-bridge-protocol-route-channel",

  instantiate: (di) => {
    const getRouter = () => di.inject(lensProtocolRouterMainInjectable);

    return {
      id: "protocol-handler:route",
      request: async (payload: unknown) => {
        if (typeof payload !== "string") {
          throw new Error("The payload of protocol-handler:route is the link as a string");
        }

        const router = getRouter();

        router.rendererLoaded.set(true);
        await router.route(payload);

        return null;
      },
    };
  },

  injectionToken: nativeBridgeChannelInjectionToken,
});

export default protocolRouteChannelInjectable;
