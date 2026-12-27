/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 *
 * @vitest-environment node
 */

import { type ChildProcess, spawn } from "node:child_process";
import { mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { afterEach, beforeEach, describe, expect, it } from "vitest";

// These tests run the watchdog in real processes: a stand-in for the native
// app starts a stand-in for the sidecar, which starts a child in its process
// group, as the sidecar starts the Kubernetes proxy, and then blocks its main
// loop for good. Node runs the module of the watchdog without a build.

const watchdogModule = new URL("./sidecar-watchdog.ts", import.meta.url).href;

const isRunning = (pid: number) => {
  try {
    process.kill(pid, 0);

    return true;
  } catch {
    return false;
  }
};

const waitFor = async (condition: () => boolean, timeout: number) => {
  const deadline = Date.now() + timeout;

  while (!condition() && Date.now() < deadline) {
    await new Promise((resolve) => setTimeout(resolve, 20));
  }

  return condition();
};

describe("the watchdog thread of the sidecar", () => {
  let directory: string;
  let pidsFile: string;
  let started: ChildProcess[];
  let pids: number[];

  beforeEach(() => {
    directory = mkdtempSync(join(tmpdir(), "sidecar-watchdog-"));
    pidsFile = join(directory, "pids.json");
    started = [];
    pids = [];
  });

  afterEach(() => {
    for (const child of started) {
      child.kill("SIGKILL");
    }

    for (const pid of pids) {
      try {
        process.kill(pid, "SIGKILL");
      } catch {
        // Already gone.
      }
    }

    rmSync(directory, { recursive: true, force: true });
  });

  /** Writes the stand-in for the sidecar. `parent` is the parent process it gives the watchdog. */
  const writeSidecar = (parent: string) => {
    const sidecar = join(directory, "sidecar.mjs");

    writeFileSync(
      sidecar,
      `import { spawn } from "node:child_process";
import { writeFileSync } from "node:fs";
import { startSidecarWatchdog } from ${JSON.stringify(watchdogModule)};

const child = spawn("sleep", ["600"], { stdio: "ignore" });
startSidecarWatchdog({ parent: ${parent}, checkInterval: 50, exitDelay: 300 });
writeFileSync(${JSON.stringify(pidsFile)}, JSON.stringify({ sidecar: process.pid, child: child.pid }));

for (;;) {}
`,
    );

    return sidecar;
  };

  const readPids = async () => {
    expect(
      await waitFor(() => {
        try {
          JSON.parse(readFileSync(pidsFile, "utf8"));

          return true;
        } catch {
          return false;
        }
      }, 10_000),
    ).toBe(true);

    const { sidecar, child } = JSON.parse(readFileSync(pidsFile, "utf8")) as { sidecar: number; child: number };

    pids.push(sidecar, child);

    return { sidecar, child };
  };

  it("ends the process group of the sidecar when the native app is killed and the main loop is blocked", async () => {
    const sidecar = writeSidecar("process.ppid");
    const nativeApp = join(directory, "native-app.mjs");

    // Like the native app, start the sidecar as the leader of a process group of its own.
    writeFileSync(
      nativeApp,
      `import { spawn } from "node:child_process";

spawn(process.execPath, [${JSON.stringify(sidecar)}], { detached: true, stdio: "ignore" });
setInterval(() => {}, 1000);
`,
    );

    const app = spawn(process.execPath, [nativeApp], { stdio: "ignore" });

    started.push(app);

    const { sidecar: sidecarPid, child } = await readPids();

    // The sidecar keeps running while the native app runs.
    await new Promise((resolve) => setTimeout(resolve, 500));
    expect(isRunning(sidecarPid)).toBe(true);
    expect(isRunning(child)).toBe(true);

    app.kill("SIGKILL");

    expect(await waitFor(() => !isRunning(sidecarPid) && !isRunning(child), 10_000)).toBe(true);
  }, 30_000);

  it("ends the process group at once when the native app was gone before the watchdog started", async () => {
    const sidecar = spawn(process.execPath, [writeSidecar("1")], { detached: true, stdio: "ignore" });

    started.push(sidecar);

    const { sidecar: sidecarPid, child } = await readPids();

    expect(await waitFor(() => !isRunning(sidecarPid) && !isRunning(child), 10_000)).toBe(true);
  }, 30_000);

  it("kills only the sidecar when it does not lead a process group, which leaves other groups alone", async () => {
    // Without `detached`, the sidecar is in the process group of this test.
    const sidecar = spawn(process.execPath, [writeSidecar("1")], { stdio: "ignore" });

    started.push(sidecar);

    const { sidecar: sidecarPid, child } = await readPids();

    expect(await waitFor(() => !isRunning(sidecarPid), 10_000)).toBe(true);
    expect(isRunning(child)).toBe(true);
  }, 30_000);
});
