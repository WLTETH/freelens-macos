/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import { getInjectable } from "@ogre-tools/injectable";
import { onQuitOfBackEndInjectionToken } from "../start-main-application/runnable-tokens/phases";
import nativeBridgeServerInjectable from "./native-bridge-server.injectable";

/** Closes the control channel, with close code 4500, when the sidecar quits. */
const stopNativeBridgeInjectable = getInjectable({
  id: "stop-native-bridge",

  instantiate: (di) => ({
    run: async () => {
      const state = di.inject(nativeBridgeServerInjectable);
      const server = state.server;

      state.server = undefined;
      await server?.close();
    },
  }),

  injectionToken: onQuitOfBackEndInjectionToken,
});

export default stopNativeBridgeInjectable;
