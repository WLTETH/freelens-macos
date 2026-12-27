/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import { readFileSync } from "node:fs";
import { expect, it } from "vitest";

it("applies the Electron script and image policy before loading the extension host", () => {
  const html = readFileSync(new URL("./index.html", import.meta.url), "utf8");
  const { config } = JSON.parse(readFileSync(new URL("../../package.json", import.meta.url), "utf8"));
  const head = html.split("<script")[0];
  const policy = head.match(/<meta\s+http-equiv="Content-Security-Policy"\s+content="([^"]+)"/)?.[1];

  expect(policy).toEqual(
    config.contentSecurityPolicy.replace(/frame-src [^;]+/, "worker-src 'self' blob:; frame-src https:"),
  );
});
