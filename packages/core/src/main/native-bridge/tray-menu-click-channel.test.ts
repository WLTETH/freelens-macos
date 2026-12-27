/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import { computed, observable } from "mobx";
import { beforeEach, describe, expect, it, vi } from "vitest";
import { getDiForUnitTesting } from "../getDiForUnitTesting";
import trayMenuItemsInjectable from "../tray/tray-menu-item/tray-menu-items.injectable";
import trayMenuClickChannelInjectable from "./tray-menu-click-channel.injectable";

import type { Mock } from "vitest";

import type { TrayMenuItem } from "../tray/tray-menu-item/tray-menu-item-injection-token";
import type { NativeBridgeChannel } from "./native-bridge-channel-injection-token";

describe("clicking a tray menu item from the native app", () => {
  let channel: NativeBridgeChannel;
  let click: Mock<() => void>;
  let enabled: { value: boolean };

  beforeEach(() => {
    const di = getDiForUnitTesting();

    click = vi.fn();
    enabled = observable({ value: true });

    const item: TrayMenuItem = {
      id: "open-app",
      parentId: null,
      orderNumber: 10,
      enabled: computed(() => enabled.value),
      visible: computed(() => true),
      label: computed(() => "Open Freelens"),
      click,
    };

    di.override(trayMenuItemsInjectable, () => computed(() => [item]));
    channel = di.inject(trayMenuClickChannelInjectable);
  });

  it("is the tray-menu:click request channel", () => {
    expect(channel.id).toBe("tray-menu:click");
  });

  it("runs the action of an enabled item and answers null", async () => {
    expect(await channel.request?.({ id: "open-app" })).toBeNull();
    expect(click).toHaveBeenCalledTimes(1);
  });

  it("does nothing for a disabled item, as the Electron tray does", async () => {
    enabled.value = false;

    expect(await channel.request?.({ id: "open-app" })).toBeNull();
    expect(click).not.toHaveBeenCalled();
  });

  it("fails for an unknown item", async () => {
    await expect(channel.request?.({ id: "no-such-item" })).rejects.toThrow('No tray menu item "no-such-item"');
    expect(click).not.toHaveBeenCalled();
  });

  it("fails for a payload without a string id", async () => {
    await expect(channel.request?.({ id: 1 })).rejects.toThrow('The payload must be an object with a string "id"');
  });
});
