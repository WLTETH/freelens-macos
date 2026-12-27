/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

const toText = (value: unknown) =>
  ["string", "number", "bigint", "boolean"].includes(typeof value) &&
  !(typeof value === "number" && !Number.isFinite(value))
    ? String(value)
    : "";

// `encodeURIComponent` leaves the same characters as Node does.
const toPair = (name: string, value: unknown) => `${encodeURIComponent(name)}=${encodeURIComponent(toText(value))}`;

export const stringify = (query: Record<string, unknown>): string =>
  Object.entries(query)
    .flatMap(([name, value]) =>
      Array.isArray(value) ? value.map((item) => toPair(name, item)) : [toPair(name, value)],
    )
    .join("&");
