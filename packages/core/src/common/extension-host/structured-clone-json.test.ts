/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import { observable } from "mobx";
import { describe, expect, it } from "vitest";
import { decodeStructuredClone, encodeStructuredClone } from "./structured-clone-json";

const roundTrip = (value: unknown): any => decodeStructuredClone(encodeStructuredClone(value));

describe("structured clone as JSON", () => {
  it.each([
    ["undefined", undefined],
    ["null", null],
    ["NaN", Number.NaN],
    ["Infinity", Number.POSITIVE_INFINITY],
    ["-Infinity", Number.NEGATIVE_INFINITY],
    ["-0", -0],
    ["a bigint", 12345678901234567890n],
    ["a string with a lone surrogate", "a\ud800b"],
    ["a nested object", { a: [1, "two", { three: undefined }], b: null }],
    ["an array that looks like a tag", ["u"]],
    ["a Date", new Date(1234)],
    ["a RegExp", /a+b/giu],
    ["a Map with object keys", new Map<unknown, unknown>([[{ a: 1 }, new Set([1, undefined])]])],
    ["a typed array", new Float32Array([1.5, -2])],
    ["a bigint array", new BigInt64Array([1n, -1n])],
    ["an empty ArrayBuffer", new ArrayBuffer(0)],
  ])("carries %s", (_name, value) => {
    expect(roundTrip(value)).toStrictEqual(value);
  });

  it("carries an invalid Date", () => {
    expect(roundTrip(new Date(Number.NaN)).getTime()).toBeNaN();
  });

  it("carries the holes and the extra keys of an array", () => {
    const array = Object.assign([1, , 3], { extra: true });
    const result = roundTrip(array);

    expect(result).toHaveLength(3);
    expect(1 in result).toBe(false);
    expect(result.extra).toBe(true);
  });

  it("carries cycles and shared references", () => {
    const shared = { name: "shared" };
    const value: Record<string, unknown> = { first: shared, second: shared, map: new Map() };

    value.self = value;
    (value.map as Map<unknown, unknown>).set("root", value);

    const result = roundTrip(value);

    expect(result.self).toBe(result);
    expect(result.map.get("root")).toBe(result);
    expect(result.first).toBe(result.second);
  });

  it("counts every kind of object for the references after it", () => {
    const last = { name: "last" };
    const values = [new Date(0), /a/, new Error("x"), new Uint8Array(1), new ArrayBuffer(1), Object(1), last, last];
    const result = roundTrip(values);

    expect(result[7]).toBe(result[6]);
    expect(result[6]).toEqual(last);
  });

  it("carries an error with its name, stack and cause", () => {
    const result = roundTrip(new TypeError("wrong", { cause: new Error("why") }));

    expect(result).toBeInstanceOf(TypeError);
    expect(result.message).toBe("wrong");
    expect(result.stack).toContain("wrong");
    expect(result.cause.message).toBe("why");
  });

  it("carries only the bytes of a view, not the buffer around them", () => {
    const pool = new Uint8Array([1, 2, 3, 4]).buffer;
    const result = roundTrip(new Uint8Array(pool, 1, 2));

    expect([...result]).toEqual([2, 3]);
    expect(result.buffer.byteLength).toBe(2);
  });

  it("carries more bytes than a call takes arguments", () => {
    const bytes = new Uint8Array(1_000_000).fill(7);

    expect(roundTrip(bytes)).toEqual(bytes);
  });

  it("keeps a __proto__ key as a key", () => {
    const result = roundTrip(JSON.parse('{"__proto__":{"polluted":true}}'));

    expect(Object.getPrototypeOf(result)).toBe(Object.prototype);
    expect(result.polluted).toBeUndefined();
    expect(Object.keys(result)).toEqual(["__proto__"]);
  });

  it("carries observables as plain values", () => {
    const value = observable({ list: [1, 2], map: observable.map([["a", 1]]) });

    expect(roundTrip(value)).toEqual({ list: [1, 2], map: new Map([["a", 1]]) });
  });

  it.each([
    ["a function", () => {}],
    ["a symbol", Symbol("a")],
    ["a promise", Promise.resolve()],
    ["a DOM node", document.createElement("div")],
  ])("refuses %s, as structured cloning does", (_name, value) => {
    expect(() => encodeStructuredClone({ value })).toThrow(expect.objectContaining({ name: "DataCloneError" }));
  });

  it.each(["{}", '["?"]', '["#",0]', '["#","__proto__"]', '["a",1,0,["#","0"]]', '["v","Function","AA=="]'])(
    "refuses the text %s",
    (text) => {
      expect(() => decodeStructuredClone(text)).toThrow(TypeError);
    },
  );
});
