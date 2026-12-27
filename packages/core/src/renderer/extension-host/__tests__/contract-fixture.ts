/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import { readFileSync, writeFileSync } from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";
import { expect } from "vitest";

const directory = path.resolve(
  path.dirname(fileURLToPath(import.meta.url)),
  "../../../../../../macos/contract/extension-host",
);

/**
 * Compares messages with a fixture that the Swift side decodes. Run the tests
 * with `UPDATE_CONTRACT_FIXTURES=1` to write the fixtures after a change of
 * the messages, and `pnpm biome check --write macos/contract` after that.
 */
export const expectToMatchFixture = (name: string, messages: unknown[]) => {
  const file = path.join(directory, name);

  if (process.env.UPDATE_CONTRACT_FIXTURES) {
    writeFileSync(file, JSON.stringify(messages, undefined, 2));
  }

  // As JSON, which has no `undefined`.
  expect(JSON.parse(JSON.stringify(messages))).toEqual(JSON.parse(readFileSync(file, "utf8")));
};
