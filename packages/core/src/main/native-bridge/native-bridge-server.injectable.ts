/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import { getInjectable } from "@ogre-tools/injectable";

import type { ControlServer } from "./control-server";

/** The running control channel server, from its start until the sidecar stops. */
const nativeBridgeServerInjectable = getInjectable({
  id: "native-bridge-server",
  instantiate: (): { server?: ControlServer } => ({}),
});

export default nativeBridgeServerInjectable;
