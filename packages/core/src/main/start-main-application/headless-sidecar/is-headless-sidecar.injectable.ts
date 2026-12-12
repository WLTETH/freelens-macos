/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import { getInjectable } from "@ogre-tools/injectable";

/**
 * The key of the global flag that the sidecar entry
 * (`freelens/src/sidecar/mark-headless-sidecar.ts`) sets before the main
 * process starts. The sidecar entry cannot reach the DI container, because it
 * runs the bundle of the Electron main process as it is, so it uses a global.
 */
export const headlessSidecarGlobalKey = Symbol.for("freelens.headless-sidecar");

/**
 * True when the main process runs as the headless sidecar of the native macOS
 * app: no windows, no tray, no Dock icon. The Electron app leaves the flag
 * unset, so this is false there.
 */
const isHeadlessSidecarInjectable = getInjectable({
  id: "is-headless-sidecar",
  instantiate: () => (globalThis as Record<symbol, unknown>)[headlessSidecarGlobalKey] === true,
});

export default isHeadlessSidecarInjectable;
