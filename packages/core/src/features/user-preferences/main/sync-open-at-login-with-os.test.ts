/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import { runInAction } from "mobx";
import { beforeEach, describe, expect, it, vi } from "vitest";
import setLoginItemSettingsInjectable from "../../../main/electron-app/features/set-login-item-settings.injectable";
import { getDiForUnitTesting } from "../../../main/getDiForUnitTesting";
import isHeadlessSidecarInjectable from "../../../main/start-main-application/headless-sidecar/is-headless-sidecar.injectable";
import userPreferencesStateInjectable from "../common/state.injectable";
import setupSyncOpenAtLoginWithOsInjectable from "./sync-open-at-login-with-os.injectable";

import type { DiContainer } from "@ogre-tools/injectable";
import type { Mock } from "vitest";

describe("syncing open at login with the OS", () => {
  let di: DiContainer;
  let setLoginItemSettings: Mock;

  beforeEach(() => {
    di = getDiForUnitTesting();
    setLoginItemSettings = vi.fn();
    di.override(setLoginItemSettingsInjectable, () => setLoginItemSettings);
  });

  it("sets the login item in the Electron app, and again when the preference changes", () => {
    di.override(isHeadlessSidecarInjectable, () => false);
    const state = di.inject(userPreferencesStateInjectable);

    runInAction(() => {
      state.openAtLogin = false;
    });
    di.inject(setupSyncOpenAtLoginWithOsInjectable).run();
    runInAction(() => {
      state.openAtLogin = true;
    });

    expect(setLoginItemSettings.mock.calls).toEqual([
      [{ openAtLogin: false, args: ["--hidden"] }],
      [{ openAtLogin: true, args: ["--hidden"] }],
    ]);
  });

  it("never sets the login item in the headless sidecar", () => {
    di.override(isHeadlessSidecarInjectable, () => true);
    const state = di.inject(userPreferencesStateInjectable);

    di.inject(setupSyncOpenAtLoginWithOsInjectable).run();
    runInAction(() => {
      state.openAtLogin = true;
    });

    expect(setLoginItemSettings).not.toHaveBeenCalled();
  });
});
