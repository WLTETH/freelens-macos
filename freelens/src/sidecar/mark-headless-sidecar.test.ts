/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import { afterEach, describe, expect, it } from "vitest";

// The same key as `headlessSidecarGlobalKey` of @freelensapp/core, whose test
// pins it too.
const key = Symbol.for("freelens.headless-sidecar");
const globalFlags = globalThis as Record<symbol, unknown>;

describe("the sidecar entry", () => {
  afterEach(() => {
    delete globalFlags[key];
  });

  it("sets the headless flag when its first import runs", async () => {
    expect(globalFlags[key]).toBeUndefined();

    await import("./mark-headless-sidecar");

    expect(globalFlags[key]).toBe(true);
  });
});
