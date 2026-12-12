/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

// The first import of the sidecar entry. It sets the flag that
// `is-headless-sidecar.injectable.ts` of @freelensapp/core reads, before the
// main process starts. The build puts this module in a chunk of its own, so
// that it runs before main.js (see electron.vite.config.ts). It imports
// nothing, so that it stays out of the chunk of main.js.

(globalThis as Record<symbol, unknown>)[Symbol.for("freelens.headless-sidecar")] = true;

// A module without imports or exports is a script to TypeScript.
export {};
