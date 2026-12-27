/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import { getInjectable } from "@ogre-tools/injectable";
import { startSidecarWatchdog } from "./sidecar-watchdog";

/** Starts the thread that ends the process group of the sidecar when the native app is gone. */
const startSidecarWatchdogInjectable = getInjectable({
  id: "start-sidecar-watchdog",
  instantiate: () => startSidecarWatchdog,
  causesSideEffects: true,
});

export default startSidecarWatchdogInjectable;
