/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

// What `freelens/src/extension-host` builds the extension host of the native
// macOS app from, on top of `@freelensapp/core/renderer`.

export { assertSingleInstances } from "./assert-single-instances";
export { registerExtensionHost, startExtensionHost } from "./extension-host";

export type { NativeApp } from "./native-app-injection-token";
export type { FrameToNativeMessage, NativeToFrameMessage } from "./native-messages";
