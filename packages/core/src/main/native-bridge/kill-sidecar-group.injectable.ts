/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import { getInjectable } from "@ogre-tools/injectable";
import { killSidecarGroup } from "./sidecar-watchdog";

/** Sends SIGKILL to the process group of the sidecar, the sidecar included. */
const killSidecarGroupInjectable = getInjectable({
  id: "kill-sidecar-group",
  instantiate: () => killSidecarGroup,
  causesSideEffects: true,
});

export default killSidecarGroupInjectable;
