/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import { getInjectable } from "@ogre-tools/injectable";
import { writePipeHandshake } from "./pipe-handshake";

import type { PipeHandshake } from "./protocol";

const writePipeHandshakeInjectable = getInjectable({
  id: "write-pipe-handshake",
  instantiate: () => (handshake: PipeHandshake) => writePipeHandshake(handshake),
  causesSideEffects: true,
});

export default writePipeHandshakeInjectable;
