/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import { writeSync } from "node:fs";
import { loggerInjectionToken } from "@freelensapp/logger";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import electronAppInjectable from "../../electron-app/electron-app.injectable";
import electronDialogInjectable from "../../electron-app/features/electron-dialog.injectable";
import focusApplicationInjectable from "../../electron-app/features/focus-application.injectable";
import shouldStartHiddenInjectable from "../../electron-app/features/should-start-hidden.injectable";
import showErrorPopupInjectable from "../../electron-app/features/show-error-popup.injectable";
import hideDockInHeadlessSidecarInjectable from "../../electron-app/runnables/dock-visibility/hide-dock-in-headless-sidecar.injectable";
import showDockForFirstOpenedWindowInjectable from "../../electron-app/runnables/dock-visibility/show-dock-for-first-opened-window.injectable";
import setupDeepLinkingInjectable from "../../electron-app/runnables/setup-deep-linking.injectable";
import setupMainWindowVisibilityAfterActivationInjectable from "../../electron-app/runnables/setup-main-window-visibility-after-activation.injectable";
import { getDiForUnitTesting } from "../../getDiForUnitTesting";
import stopShellSessionsInjectable from "../../native-bridge/stop-shell-sessions.injectable";
import commandLineArgumentsInjectable from "../../utils/command-line-arguments.injectable";
import createFirstApplicationWindowInjectable from "../lens-window/application-window/create-first-application-window.injectable";
import getCurrentApplicationWindowInjectable from "../lens-window/application-window/get-current-application-window.injectable";
import navigateInjectable from "../lens-window/navigate.injectable";
import navigateForExtensionInjectable from "../lens-window/navigate-for-extension.injectable";
import showApplicationWindowInjectable from "../lens-window/show-application-window.injectable";
import splashWindowInjectable from "../lens-window/splash-window/splash-window.injectable";
import showInitialWindowInjectable from "../runnables/show-initial-window.injectable";
import showLoadingInjectable from "../runnables/show-loading.injectable";
import exitOnUncaughtExceptionInHeadlessSidecarInjectable from "./exit-on-uncaught-exception-in-headless-sidecar.injectable";
import isHeadlessSidecarInjectable, { headlessSidecarGlobalKey } from "./is-headless-sidecar.injectable";
import logHeadlessSidecarReadyInjectable from "./log-headless-sidecar-ready.injectable";

import type { DiContainer } from "@ogre-tools/injectable";
import type { Mock } from "vitest";

vi.mock("node:fs", async (importOriginal) => ({
  ...(await importOriginal<typeof import("node:fs")>()),
  writeSync: vi.fn(),
}));

const globalFlags = globalThis as Record<symbol, unknown>;

describe("the headless sidecar flag", () => {
  afterEach(() => {
    delete globalFlags[headlessSidecarGlobalKey];
  });

  it("uses the key that the sidecar entry of freelens sets", () => {
    expect(headlessSidecarGlobalKey).toBe(Symbol.for("freelens.headless-sidecar"));
  });

  it("is false when the sidecar entry did not set the global flag", () => {
    expect(getDiForUnitTesting().inject(isHeadlessSidecarInjectable)).toBe(false);
  });

  it("is true when the sidecar entry set the global flag", () => {
    globalFlags[headlessSidecarGlobalKey] = true;

    expect(getDiForUnitTesting().inject(isHeadlessSidecarInjectable)).toBe(true);
  });

  it("is false for a value other than true", () => {
    globalFlags[headlessSidecarGlobalKey] = "true";

    expect(getDiForUnitTesting().inject(isHeadlessSidecarInjectable)).toBe(false);
  });
});

describe.each([
  { headless: true, title: "in the headless sidecar" },
  { headless: false, title: "in the Electron app" },
])("starting the main process $title", ({ headless }) => {
  let di: DiContainer;
  let app: {
    on: Mock;
    setAsDefaultProtocolClient: Mock;
    setActivationPolicy: Mock;
    dock: { show: Mock; hide: Mock };
    exit: Mock;
  };
  let splashWindow: { start: Mock; close: Mock; show: Mock; isStarting: boolean; isVisible: boolean };
  let applicationWindow: { start: Mock; show: Mock; send: Mock; isStarting: boolean; isVisible: boolean };
  let createFirstApplicationWindow: Mock;
  let info: Mock;
  let error: Mock;
  let showErrorBox: Mock;

  beforeEach(() => {
    di = getDiForUnitTesting();

    app = {
      on: vi.fn(),
      setAsDefaultProtocolClient: vi.fn(() => true),
      setActivationPolicy: vi.fn(),
      dock: { show: vi.fn(), hide: vi.fn() },
      exit: vi.fn(),
    };
    splashWindow = { start: vi.fn(), close: vi.fn(), show: vi.fn(), isStarting: false, isVisible: false };
    applicationWindow = { start: vi.fn(), show: vi.fn(), send: vi.fn(), isStarting: false, isVisible: false };
    createFirstApplicationWindow = vi.fn(() => applicationWindow);
    info = vi.fn();
    error = vi.fn();
    showErrorBox = vi.fn();

    di.override(isHeadlessSidecarInjectable, () => headless);
    di.override(electronAppInjectable, () => app as never);
    di.override(shouldStartHiddenInjectable, () => false);
    di.override(commandLineArgumentsInjectable, () => []);
    di.override(splashWindowInjectable, () => splashWindow as never);
    di.override(createFirstApplicationWindowInjectable, () => createFirstApplicationWindow);
    di.override(focusApplicationInjectable, () => () => {});
    di.override(electronDialogInjectable, () => ({ showErrorBox }) as never);
    di.override(loggerInjectionToken, () => ({ info, warn: vi.fn(), error, debug: vi.fn() }) as never);
  });

  it(headless ? "shows no loading window" : "shows the loading window", async () => {
    await di.inject(showLoadingInjectable).run();

    expect(splashWindow.start).toHaveBeenCalledTimes(headless ? 0 : 1);
  });

  it(headless ? "opens no first window" : "opens the first window", async () => {
    await di.inject(showInitialWindowInjectable).run();

    expect(createFirstApplicationWindow).toHaveBeenCalledTimes(headless ? 0 : 1);
  });

  it(headless ? "shows no window on request" : "shows a window on request", async () => {
    await di.inject(showApplicationWindowInjectable)();

    expect(createFirstApplicationWindow).toHaveBeenCalledTimes(headless ? 0 : 1);
  });

  it(headless ? "hides the Dock icon" : "leaves the Dock icon alone", () => {
    di.inject(hideDockInHeadlessSidecarInjectable).run();

    expect(app.dock.hide).toHaveBeenCalledTimes(headless ? 1 : 0);
    expect(app.setActivationPolicy.mock.calls).toEqual(headless ? [["accessory"]] : []);
  });

  it(headless ? "does not show the Dock icon for a window" : "shows the Dock icon for a window", () => {
    di.inject(showDockForFirstOpenedWindowInjectable).run();

    expect(app.dock.show).toHaveBeenCalledTimes(headless ? 0 : 1);
  });

  it(headless ? "does not open a window on activation" : "opens a window on activation", () => {
    // The unit-test container replaces this runnable, so instantiate the real one.
    setupMainWindowVisibilityAfterActivationInjectable.instantiate(di).run();

    expect(app.on.mock.calls.map(([event]) => event)).toEqual(headless ? [] : ["activate"]);
  });

  it(headless ? "leaves freelens:// to the native app" : "registers itself for freelens://", async () => {
    // The unit-test container replaces this runnable, so instantiate the real one.
    await setupDeepLinkingInjectable.instantiate(di).run();

    expect(app.setAsDefaultProtocolClient).toHaveBeenCalledTimes(headless ? 0 : 1);
  });

  it(headless ? "logs that the sidecar is ready" : "does not log a sidecar ready line", () => {
    di.inject(logHeadlessSidecarReadyInjectable).run();

    expect(info.mock.calls).toEqual(headless ? [["[SIDECAR]: headless sidecar is ready"]] : []);
  });

  it(headless ? "logs an error popup instead of showing it" : "shows an error popup", () => {
    di.inject(showErrorPopupInjectable)("Freelens Error", "Could not load extensions");

    expect(showErrorBox.mock.calls).toEqual(headless ? [] : [["Freelens Error", "Could not load extensions"]]);
    expect(error.mock.calls).toEqual(headless ? [["Freelens Error: Could not load extensions"]] : []);
  });

  it(
    headless ? "logs an uncaught exception and exits with a non-zero code" : "leaves uncaught exceptions to Electron",
    () => {
      const stopShellSessions = vi.fn();

      di.override(stopShellSessionsInjectable, () => stopShellSessions);

      const on = vi.spyOn(process, "on").mockImplementation(() => process);
      let handlers: unknown[];

      try {
        di.inject(exitOnUncaughtExceptionInHeadlessSidecarInjectable).run();
        handlers = on.mock.calls.filter(([event]) => event === "uncaughtException").map(([, handler]) => handler);
      } finally {
        on.mockRestore();
      }

      expect(handlers).toHaveLength(headless ? 1 : 0);

      if (headless) {
        const thrown = new Error("some error");

        vi.mocked(writeSync).mockClear();

        (handlers[0] as (error: Error) => void)(thrown);

        expect(error.mock.calls).toEqual([["[SIDECAR]: uncaught exception, exiting", thrown]]);
        // The logger writes asynchronously, and the exit would lose its line.
        expect(vi.mocked(writeSync).mock.calls).toEqual([
          [2, `[SIDECAR]: uncaught exception, exiting: ${thrown.stack}\n`],
        ]);
        expect(stopShellSessions).toHaveBeenCalledTimes(1);
        expect(app.exit.mock.calls).toEqual([[1]]);
        expect(vi.mocked(writeSync).mock.invocationCallOrder[0]).toBeLessThan(app.exit.mock.invocationCallOrder[0]);
      }
    },
  );

  it(headless ? "navigates nowhere, without an error" : "navigates in the window", async () => {
    di.override(
      getCurrentApplicationWindowInjectable,
      () => () => (headless ? undefined : (applicationWindow as never)),
    );

    await di.inject(navigateInjectable)("/some-route");
    await di.inject(navigateForExtensionInjectable)("some-extension", "some-page");

    expect(applicationWindow.send).toHaveBeenCalledTimes(headless ? 0 : 2);
  });
});
