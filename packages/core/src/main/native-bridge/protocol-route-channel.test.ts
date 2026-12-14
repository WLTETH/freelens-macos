/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import { observable } from "mobx";
import { beforeEach, describe, expect, it, vi } from "vitest";
import { getDiForUnitTesting } from "../getDiForUnitTesting";
import lensProtocolRouterMainInjectable from "../protocol-handler/lens-protocol-router-main/lens-protocol-router-main.injectable";
import protocolRouteChannelInjectable from "./protocol-route-channel.injectable";

import type { Mock } from "vitest";

import type { NativeBridgeChannel } from "./native-bridge-channel-injection-token";

describe("routing a freelens:// link from the native app", () => {
  let channel: NativeBridgeChannel;
  let route: Mock<(url: string) => Promise<void>>;
  let rendererLoaded: ReturnType<typeof observable.box<boolean>>;
  let routerWasInjected: boolean;

  beforeEach(() => {
    const di = getDiForUnitTesting();

    route = vi.fn(async () => {});
    rendererLoaded = observable.box(false);
    routerWasInjected = false;

    di.override(lensProtocolRouterMainInjectable, () => {
      routerWasInjected = true;

      return { route, rendererLoaded } as never;
    });

    channel = di.inject(protocolRouteChannelInjectable);
  });

  it("is the protocol-handler:route request channel", () => {
    expect(channel.id).toBe("protocol-handler:route");
  });

  it("does not touch the protocol router until a link arrives", () => {
    expect(routerWasInjected).toBe(false);
  });

  it("routes the link in main and answers null", async () => {
    expect(await channel.request?.("freelens://extension/a/b")).toBeNull();
    expect(route).toHaveBeenCalledExactlyOnceWith("freelens://extension/a/b");
  });

  it("marks the native app as the loaded renderer, so the result is broadcast", async () => {
    await channel.request?.("freelens://extension/a/b");

    expect(rendererLoaded.get()).toBe(true);
  });

  it("fails for a payload that is not a string", async () => {
    await expect(channel.request?.({ url: "freelens://app/" })).rejects.toThrow("as a string");
    expect(route).not.toHaveBeenCalled();
  });
});
