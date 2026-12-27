/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import * as Mobx from "mobx";
import React from "react";
import { afterEach, describe, expect, it, vi } from "vitest";
import { assertSingleInstances } from "./assert-single-instances";
import { clusterAddress, fetchWithRequestHeader } from "./kubernetes-path";
import { clipPathWithout } from "./visible-rects";

describe("assertSingleInstances", () => {
  it("accepts the instances of the host", () => {
    expect(() => assertSingleInstances({ React, Mobx })).not.toThrow();
  });

  it("names a second mobx, which nothing else notices", () => {
    expect(() => assertSingleInstances({ React, Mobx: { ...Mobx } })).toThrow("of the host of Mobx");
  });

  it("refuses a global that is not there", () => {
    expect(() => assertSingleInstances(undefined)).toThrow("React and Mobx");
  });
});

describe("the requests to clusters", () => {
  const origin = "http://localhost:3000";
  const fetchMock = vi.fn(async (_input: unknown, _init?: RequestInit) => new Response());
  const send = async (url: string, init?: object) => {
    vi.stubGlobal("fetch", fetchMock);
    await fetchWithRequestHeader(origin, { name: "x-some-header", value: "some-value" })(url, init);

    return new Headers(fetchMock.mock.lastCall?.[1]?.headers);
  };

  afterEach(() => {
    vi.unstubAllGlobals();
    fetchMock.mockClear();
  });

  it("add the header to a request under the origin, and keep its own headers", async () => {
    const headers = await send(`${clusterAddress(origin, "some-cluster")}/api-kube/version`, {
      headers: { accept: "a/b" },
    });

    expect(headers.get("x-some-header")).toBe("some-value");
    expect(headers.get("accept")).toBe("a/b");
  });

  it.each([
    "https://example.com/k8s/some-cluster/",
    "http://localhost:3000/assets/index.js",
    "freelens-extension://extensions/a/b/k8s/c.js",
  ])("do not give the header to %s", async (url) => {
    expect((await send(url)).has("x-some-header")).toBe(false);
  });
});

describe("clipPathWithout", () => {
  const rect = { x: 10, y: 10, width: 100, height: 100 };

  it("clips nothing when no occluder covers the element", () => {
    expect(clipPathWithout(rect, [{ x: 200, y: 0, width: 10, height: 10 }])).toBeUndefined();
  });

  it("cuts overlapping occluders out once", () => {
    expect(
      clipPathWithout(rect, [
        { x: 60, y: 0, width: 100, height: 200 },
        { x: 10, y: 60, width: 100, height: 100 },
      ]),
    ).toBe('path("M0 0h50v50h-50z")');
  });

  it("hides an element that is covered", () => {
    expect(clipPathWithout(rect, [{ x: 0, y: 0, width: 200, height: 200 }])).toBe('path("M0 0z")');
  });
});
