/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import { loggerInjectionToken } from "@freelensapp/logger";
import { beforeEach, describe, expect, it, vi } from "vitest";
import { getDiForUnitTesting } from "../../getDiForUnitTesting";
import { sidecarAlreadyRunningExitCode } from "../../native-bridge/sidecar-exit-codes";
import isHeadlessSidecarInjectable from "../../start-main-application/headless-sidecar/is-headless-sidecar.injectable";
import electronAppInjectable from "../electron-app.injectable";
import forceAppExitInjectable from "../features/force-app-exit.injectable";
import requestSingleInstanceLockInjectable from "../features/request-single-instance-lock.injectable";
import enforceSingleApplicationInstanceInjectable from "./enforce-single-application-instance.injectable";

import type { DiContainer } from "@ogre-tools/injectable";
import type { Mock } from "vitest";

describe.each([
  { headless: true, title: "in the headless sidecar" },
  { headless: false, title: "in the Electron app" },
])("enforcing a single instance $title", ({ headless }) => {
  let di: DiContainer;
  let exit: Mock;
  let forceAppExit: Mock;
  let hasLock: boolean;

  beforeEach(() => {
    di = getDiForUnitTesting();
    exit = vi.fn();
    forceAppExit = vi.fn();
    hasLock = true;

    di.override(isHeadlessSidecarInjectable, () => headless);
    di.override(electronAppInjectable, () => ({ exit }) as never);
    di.override(forceAppExitInjectable, () => forceAppExit);
    di.override(requestSingleInstanceLockInjectable, () => () => hasLock);
    di.override(
      loggerInjectionToken,
      () => ({ info: vi.fn(), warn: vi.fn(), error: vi.fn(), debug: vi.fn() }) as never,
    );
  });

  it("keeps running with the lock", () => {
    di.inject(enforceSingleApplicationInstanceInjectable).run();

    expect(exit).not.toHaveBeenCalled();
    expect(forceAppExit).not.toHaveBeenCalled();
  });

  if (headless) {
    it("exits with a code of its own when another Freelens holds the lock, so that the native app does not restart it", () => {
      hasLock = false;
      di.inject(enforceSingleApplicationInstanceInjectable).run();

      expect(exit).toHaveBeenCalledWith(sidecarAlreadyRunningExitCode);
      expect(forceAppExit).not.toHaveBeenCalled();
    });

    it("uses a code that neither a normal exit nor a crash has", () => {
      expect(sidecarAlreadyRunningExitCode).not.toBe(0);
      expect(sidecarAlreadyRunningExitCode).not.toBe(1);
      expect(sidecarAlreadyRunningExitCode).toBeLessThan(128);
    });
  } else {
    it("exits as before when another instance holds the lock", () => {
      hasLock = false;
      di.inject(enforceSingleApplicationInstanceInjectable).run();

      expect(forceAppExit).toHaveBeenCalledTimes(1);
      expect(exit).not.toHaveBeenCalled();
    });
  }
});
