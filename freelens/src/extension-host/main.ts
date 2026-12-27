/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

// The entry of a frame context of the extension host. README.md describes the
// start.

import { extensionHostChannels } from "@freelensapp/core/extension-host/protocol";
import { clusterId, connection, frameId } from "./frame";
import { setProcess } from "./node/globals";

import type { ExtensionHostEnvironment } from "@freelensapp/core/extension-host/protocol";

try {
  // Extensions use `crypto.subtle`, `crypto.randomUUID` and the clipboard.
  if (!isSecureContext) {
    throw new Error("WebKit does not treat the page as a secure context, so extensions do not load");
  }

  setProcess(
    (await connection.request(extensionHostChannels.open, { frame: frameId })) as ExtensionHostEnvironment,
    clusterId === undefined,
  );

  const { startHost } = await import("./host");

  await startHost(connection, clusterId);
} catch (error) {
  console.error("[EXTENSION-HOST]: failed to start", error);
  connection.send({ type: "failed", error: String(error) });
}
