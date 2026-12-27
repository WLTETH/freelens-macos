/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

// What a frame context of the extension host needs before the core loads.

export { getClusterIdFromHost } from "../utils/cluster-id-url-parsing";
export * from "./protocol";
export { decodeStructuredClone, encodeStructuredClone } from "./structured-clone-json";
