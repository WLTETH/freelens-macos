/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import { EventEmitter } from "node:events";
import { loggerInjectionToken } from "@freelensapp/logger";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import electronAppInjectable from "../electron-app/electron-app.injectable";
import { getDiForUnitTesting } from "../getDiForUnitTesting";
import shellSessionProcessesInjectable from "../shell-session/processes.injectable";
import isHeadlessSidecarInjectable from "../start-main-application/headless-sidecar/is-headless-sidecar.injectable";
import killSidecarGroupInjectable from "./kill-sidecar-group.injectable";
import sidecarLifetimeInjectable, {
  forcedExitDelay,
  parentCheckInterval,
  watchdogExitDelay,
} from "./sidecar-lifetime.injectable";
import startSidecarWatchdogInjectable from "./start-sidecar-watchdog.injectable";
import stopShellSessionsInjectable from "./stop-shell-sessions.injectable";

import type { DiContainer } from "@ogre-tools/injectable";
import type { IPty } from "node-pty";
import type { Mock } from "vitest";

describe("the lifetime of the headless sidecar", () => {
  let di: DiContainer;
  let app: EventEmitter & { quit: Mock; exit: Mock };
  let stopShellSessions: Mock;
  let killSidecarGroup: Mock;
  let startSidecarWatchdog: Mock;
  let parentProcessId: number;

  beforeEach(() => {
    vi.useFakeTimers();
    di = getDiForUnitTesting();
    // Like Electron, quit emits before-quit. Electron quits the same way for
    // SIGTERM, SIGINT and SIGHUP.
    app = Object.assign(new EventEmitter(), {
      quit: vi.fn(() => app.emit("before-quit")),
      exit: vi.fn(),
    });
    stopShellSessions = vi.fn();
    killSidecarGroup = vi.fn();
    startSidecarWatchdog = vi.fn(() => new EventEmitter());
    parentProcessId = 4242;

    di.override(electronAppInjectable, () => app as never);
    di.override(stopShellSessionsInjectable, () => stopShellSessions);
    di.override(killSidecarGroupInjectable, () => killSidecarGroup);
    di.override(startSidecarWatchdogInjectable, () => startSidecarWatchdog);
    di.override(
      loggerInjectionToken,
      () => ({ info: vi.fn(), warn: vi.fn(), error: vi.fn(), debug: vi.fn() }) as never,
    );

    vi.spyOn(process, "ppid", "get").mockImplementation(() => parentProcessId);
  });

  afterEach(() => {
    vi.restoreAllMocks();
    vi.useRealTimers();
  });

  it("does nothing in the Electron app", () => {
    di.override(isHeadlessSidecarInjectable, () => false);
    di.inject(sidecarLifetimeInjectable).run();

    app.emit("before-quit");
    parentProcessId = 1;
    vi.advanceTimersByTime(forcedExitDelay * 2);

    expect(stopShellSessions).not.toHaveBeenCalled();
    expect(app.quit).not.toHaveBeenCalled();
    expect(app.exit).not.toHaveBeenCalled();
    expect(killSidecarGroup).not.toHaveBeenCalled();
    expect(startSidecarWatchdog).not.toHaveBeenCalled();
  });

  describe("in the headless sidecar", () => {
    beforeEach(() => {
      di.override(isHeadlessSidecarInjectable, () => true);
    });

    it("adds no signal listener, which Electron's own signal handlers would replace", () => {
      const on = vi.spyOn(process, "on");

      di.inject(sidecarLifetimeInjectable).run();

      expect(on).not.toHaveBeenCalled();
    });

    it("stops the shells when the application quits, as for a signal, without quitting again", () => {
      di.inject(sidecarLifetimeInjectable).run();

      app.emit("before-quit");

      expect(stopShellSessions).toHaveBeenCalledTimes(1);
      expect(app.quit).not.toHaveBeenCalled();
    });

    it("ends its process group, with the proxies and port forwards, when the quit hangs", () => {
      di.inject(sidecarLifetimeInjectable).run();
      app.emit("before-quit");

      vi.advanceTimersByTime(forcedExitDelay - 1);
      expect(killSidecarGroup).not.toHaveBeenCalled();

      vi.advanceTimersByTime(1);
      expect(killSidecarGroup).toHaveBeenCalledTimes(1);
      expect(app.exit).not.toHaveBeenCalled();
    });

    it("starts the watchdog thread with the parent process, after the forced exit", () => {
      di.inject(sidecarLifetimeInjectable).run();

      expect(startSidecarWatchdog).toHaveBeenCalledWith({
        parent: 4242,
        checkInterval: parentCheckInterval,
        exitDelay: watchdogExitDelay,
      });
      expect(watchdogExitDelay).toBeGreaterThan(forcedExitDelay);
    });

    it("keeps running when the watchdog thread cannot start", () => {
      startSidecarWatchdog.mockImplementation(() => {
        throw new Error("no threads");
      });

      expect(() => di.inject(sidecarLifetimeInjectable).run()).not.toThrow();

      app.emit("before-quit");
      expect(stopShellSessions).toHaveBeenCalledTimes(1);
    });

    it("exits before the native app sends SIGKILL", () => {
      expect(forcedExitDelay).toBeLessThan(5000);
    });

    it("keeps running while the parent process stays", () => {
      di.inject(sidecarLifetimeInjectable).run();

      vi.advanceTimersByTime(parentCheckInterval * 10);

      expect(app.quit).not.toHaveBeenCalled();
    });

    it("stops the shells, then quits, when the native app is gone and the sidecar gets another parent", () => {
      di.inject(sidecarLifetimeInjectable).run();

      parentProcessId = 1;
      vi.advanceTimersByTime(parentCheckInterval);

      expect(stopShellSessions).toHaveBeenCalledTimes(1);
      expect(app.quit).toHaveBeenCalledTimes(1);
      expect(stopShellSessions.mock.invocationCallOrder[0]).toBeLessThan(app.quit.mock.invocationCallOrder[0]);
    });

    it("stops at once when the native app was gone before the check started", () => {
      parentProcessId = 1;
      di.inject(sidecarLifetimeInjectable).run();

      expect(stopShellSessions).toHaveBeenCalledTimes(1);
      expect(app.quit).toHaveBeenCalledTimes(1);
    });

    it("sets the forced exit even when the quit does not emit before-quit", () => {
      app.quit.mockImplementation(() => false);
      di.inject(sidecarLifetimeInjectable).run();

      parentProcessId = 1;
      vi.advanceTimersByTime(parentCheckInterval + forcedExitDelay);

      expect(killSidecarGroup).toHaveBeenCalledTimes(1);
    });

    it("does not quit again for the parent check while a quit is in progress", () => {
      di.inject(sidecarLifetimeInjectable).run();

      app.emit("before-quit");
      app.emit("before-quit");
      parentProcessId = 1;
      vi.advanceTimersByTime(parentCheckInterval * 2);

      expect(stopShellSessions).toHaveBeenCalledTimes(1);
      expect(app.quit).not.toHaveBeenCalled();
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
