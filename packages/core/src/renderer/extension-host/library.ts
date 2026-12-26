/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

// What `freelens/src/extension-host` builds the extension host of the native
// macOS app from, on top of `@freelensapp/core/renderer`.

export * from "../../common/extension-host/protocol";
export { decodeStructuredClone, encodeStructuredClone } from "../../common/extension-host/structured-clone-json";
export { getClusterIdFromHost } from "../../common/utils/cluster-id-url-parsing";
export { assertSingleInstances } from "./assert-single-instances";
export { registerExtensionHost, startExtensionHost } from "./extension-host";

export type { NativeApp } from "./native-app-injection-token";
export type { FrameToNativeMessage, NativeToFrameMessage } from "./native-messages";
