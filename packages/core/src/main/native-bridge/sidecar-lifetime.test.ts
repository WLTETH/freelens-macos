/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import { loggerInjectionToken } from "@freelensapp/logger";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import electronAppInjectable from "../electron-app/electron-app.injectable";
import { getDiForUnitTesting } from "../getDiForUnitTesting";
import shellSessionProcessesInjectable from "../shell-session/processes.injectable";
import isHeadlessSidecarInjectable from "../start-main-application/headless-sidecar/is-headless-sidecar.injectable";
import sidecarLifetimeInjectable, { forcedExitDelay, parentCheckInterval } from "./sidecar-lifetime.injectable";
import stopShellSessionsInjectable from "./stop-shell-sessions.injectable";

import type { DiContainer } from "@ogre-tools/injectable";
import type { IPty } from "node-pty";
import type { Mock } from "vitest";

describe("the lifetime of the headless sidecar", () => {
  let di: DiContainer;
  let app: { quit: Mock; exit: Mock };
  let stopShellSessions: Mock;
  let signalHandlers: Map<string, () => void>;
  let parentProcessId: number;

  beforeEach(() => {
    vi.useFakeTimers();
    di = getDiForUnitTesting();
    app = { quit: vi.fn(), exit: vi.fn() };
    stopShellSessions = vi.fn();
    signalHandlers = new Map();
    parentProcessId = 4242;

    di.override(electronAppInjectable, () => app as never);
    di.override(stopShellSessionsInjectable, () => stopShellSessions);
    di.override(
      loggerInjectionToken,
      () => ({ info: vi.fn(), warn: vi.fn(), error: vi.fn(), debug: vi.fn() }) as never,
    );

    vi.spyOn(process, "on").mockImplementation(((event: string, handler: () => void) => {
      signalHandlers.set(event, handler);

      return process;
    }) as never);
    vi.spyOn(process, "ppid", "get").mockImplementation(() => parentProcessId);
  });

  afterEach(() => {
    vi.restoreAllMocks();
    vi.useRealTimers();
  });

  it("does nothing in the Electron app", () => {
    di.override(isHeadlessSidecarInjectable, () => false);
    di.inject(sidecarLifetimeInjectable).run();

    parentProcessId = 1;
    vi.advanceTimersByTime(parentCheckInterval * 2);

    expect(signalHandlers.size).toBe(0);
    expect(app.quit).not.toHaveBeenCalled();
  });

  describe("in the headless sidecar", () => {
    beforeEach(() => {
      di.override(isHeadlessSidecarInjectable, () => true);
    });

    it.each(["SIGTERM", "SIGINT", "SIGHUP"])("stops the shells, then quits, on %s", (signal) => {
      di.inject(sidecarLifetimeInjectable).run();

      signalHandlers.get(signal)?.();

      expect(stopShellSessions).toHaveBeenCalledTimes(1);
      expect(app.quit).toHaveBeenCalledTimes(1);
      expect(stopShellSessions.mock.invocationCallOrder[0]).toBeLessThan(app.quit.mock.invocationCallOrder[0]);
    });

    it("keeps running while the parent process stays", () => {
      di.inject(sidecarLifetimeInjectable).run();

      vi.advanceTimersByTime(parentCheckInterval * 10);

      expect(app.quit).not.toHaveBeenCalled();
    });

    it("stops when the native app is gone and the sidecar gets another parent", () => {
      di.inject(sidecarLifetimeInjectable).run();

      parentProcessId = 1;
      vi.advanceTimersByTime(parentCheckInterval);

      expect(stopShellSessions).toHaveBeenCalledTimes(1);
      expect(app.quit).toHaveBeenCalledTimes(1);
    });

    it("stops at once when the native app was gone before the check started", () => {
      parentProcessId = 1;
      di.inject(sidecarLifetimeInjectable).run();

      expect(app.quit).toHaveBeenCalledTimes(1);
    });

    it("exits anyway when the quit hangs", () => {
      di.inject(sidecarLifetimeInjectable).run();
      signalHandlers.get("SIGTERM")?.();

      vi.advanceTimersByTime(forcedExitDelay - 1);
      expect(app.exit).not.toHaveBeenCalled();

      vi.advanceTimersByTime(1);
      expect(app.exit).toHaveBeenCalledWith(0);
    });

    it("exits before the native app sends SIGKILL", () => {
      expect(forcedExitDelay).toBeLessThan(5000);
    });

    it("stops once, for a second signal and for the parent check too", () => {
      di.inject(sidecarLifetimeInjectable).run();

      signalHandlers.get("SIGTERM")?.();
      signalHandlers.get("SIGINT")?.();
      parentProcessId = 1;
      vi.advanceTimersByTime(parentCheckInterval * 2);

      expect(stopShellSessions).toHaveBeenCalledTimes(1);
      expect(app.quit).toHaveBeenCalledTimes(1);
    });
  });
});

describe("stopping the shells of the terminal", () => {
  let kill: Mock;
  let processes: Map<string, IPty>;
  let stopShellSessions: () => void;

  beforeEach(() => {
    const di = getDiForUnitTesting();

    kill = vi.fn();
    vi.spyOn(process, "kill").mockImplementation(kill as never);
    processes = di.inject(shellSessionProcessesInjectable);
    stopShellSessions = di.inject(stopShellSessionsInjectable);
  });

  afterEach(() => {
    vi.restoreAllMocks();
  });

  it("sends SIGHUP to the process group of each shell, which setsid made the shell lead", () => {
    processes.set("a", { pid: 100 } as IPty);
    processes.set("b", { pid: 200 } as IPty);

    stopShellSessions();

    expect(kill.mock.calls).toEqual([
      [-100, "SIGHUP"],
      [-200, "SIGHUP"],
    ]);
  });

  it("sends SIGHUP to the shell alone when its group cannot be signalled", () => {
    processes.set("a", { pid: 100 } as IPty);
    kill.mockImplementationOnce(() => {
      throw new Error("ESRCH");
    });

    stopShellSessions();

    expect(kill.mock.calls).toEqual([
      [-100, "SIGHUP"],
      [100, "SIGHUP"],
    ]);
  });

  it("ignores a shell that is already gone", () => {
    processes.set("a", { pid: 100 } as IPty);
    kill.mockImplementation(() => {
      throw new Error("ESRCH");
    });

    expect(() => stopShellSessions()).not.toThrow();
  });

  it("never signals pid 0 or less, which would reach the sidecar's own group", () => {
    processes.set("a", { pid: 0 } as IPty);
    processes.set("b", { pid: -1 } as IPty);

    stopShellSessions();

    expect(kill).not.toHaveBeenCalled();
  });

  it("leaves the shells in the list for the clean-up on quit", () => {
    processes.set("a", { pid: 100 } as IPty);

    stopShellSessions();

    expect(processes.size).toBe(1);
  });
});
