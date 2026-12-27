/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import { beforeEach, describe, expect, it, vi } from "vitest";
import { getDiForUnitTesting } from "../../getDiForUnitTesting";
import isHeadlessSidecarInjectable from "../../start-main-application/headless-sidecar/is-headless-sidecar.injectable";
import trayIconInjectable from "../menu-icon/tray-icon.injectable";
import electronTrayInjectable from "./electron-tray.injectable";

import type { DiContainer } from "@ogre-tools/injectable";

const { Tray } = vi.hoisted(() => ({
  Tray: vi.fn(function (this: Record<string, unknown>) {
    this.setToolTip = vi.fn();
    this.setIgnoreDoubleClickEvents = vi.fn();
    this.on = vi.fn();
    this.destroy = vi.fn();
  }),
}));

vi.mock("electron", () => ({
  Tray,
  Menu: { buildFromTemplate: vi.fn() },
  ipcMain: { on: vi.fn() },
}));

describe.each([
  { headless: true, title: "in the headless sidecar", trays: 0 },
  { headless: false, title: "in the Electron app", trays: 1 },
])("starting the tray $title", ({ headless, trays }) => {
  let di: DiContainer;

  beforeEach(() => {
    Tray.mockClear();
    di = getDiForUnitTesting();
    di.override(isHeadlessSidecarInjectable, () => headless);
    di.override(trayIconInjectable, () => ({ get: () => ({ iconPath: "/some/icon.png" }) }) as never);
  });

  it(headless ? "creates no tray" : "creates the tray", () => {
    // A new instance per test, against the electron module mocked above.
    electronTrayInjectable.instantiate(di).start();

    expect(Tray).toHaveBeenCalledTimes(trays);
  });
});
