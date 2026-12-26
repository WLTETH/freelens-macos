/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import { getClusterIdFromHost, rootFrameId } from "@freelensapp/core/extension-host/protocol";
import { connect, requestPort } from "./connection";
import { IpcRenderer } from "./ipc-renderer";

// The part of a frame context that exists before the core loads, and that the
// stand-ins for Electron and Node in `node/` use.

/** The cluster of this frame context, or undefined in the root one. */
export const clusterId = getClusterIdFromHost(location.host);
export const frameId = clusterId ?? rootFrameId;
export const connection = await connect(await requestPort());
export const ipcRenderer = new IpcRenderer(connection, frameId);
