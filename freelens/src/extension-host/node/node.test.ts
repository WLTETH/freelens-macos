/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

// The stand-ins against the modules of Node that they stand in for.

import { Buffer as NodeBuffer } from "node:buffer";
import querystring from "node:querystring";
import { pathToFileURL as nodePathToFileURL } from "node:url";
import { describe, expect, it } from "vitest";
import { Buffer } from "./globals";
import { stringify } from "./querystring";
import { pathToFileURL } from "./url";

describe("the stand-ins for Node in the extension host", () => {
  it.each(["", "a", "é€😀", "x".repeat(100_000)])("encode a text as Node does (%#)", (text) => {
    const base64 = NodeBuffer.from(text).toString("base64");

    expect(Buffer.from(text).toString("base64")).toBe(base64);
    expect(Buffer.from(base64, "base64").toString()).toBe(text);
  });

  it.each(["YQ==", "YQ", "Y Q\n==", "_-8", "Zg==Zg=="])("decode the base64 %j as Node does", (text) => {
    expect([...Buffer.from(text, "base64")]).toEqual([...NodeBuffer.from(text, "base64")]);
  });

  it("have buffers over bytes", () => {
    const bytes = new Uint8Array([1, 2, 3, 4]);

    expect([...Buffer.from(bytes)]).toEqual([1, 2, 3, 4]);
    expect([...Buffer.from(bytes.buffer, 1, 2)]).toEqual([2, 3]);
    expect(Buffer.isBuffer(Buffer.from(bytes))).toBe(true);
    expect(Buffer.isBuffer(bytes)).toBe(false);
    expect(() => Buffer.from("a", "hex")).toThrow('no encoding "hex"');
  });

  it("write a query as Node does", () => {
    const query = {
      a: "b c&d",
      list: [1, "é", undefined],
      empty: "",
      no: undefined,
      nothing: null,
      yes: true,
      not: NaN,
    };

    expect(stringify(query)).toBe(querystring.stringify(query as never));
  });

  it("make the URL of a path as Node does", () => {
    const path = "/some folder/a#b?c%d/é.js";

    expect(pathToFileURL(path).href).toBe(nodePathToFileURL(path).href);
  });
});
