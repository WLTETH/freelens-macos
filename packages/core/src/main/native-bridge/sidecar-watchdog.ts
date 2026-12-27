/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import { Worker } from "node:worker_threads";

// This module imports only builtins and uses only types that erase, so that a
// test can run it with Node alone, in a process of its own.

export interface SidecarWatchdogOptions {
  /** The parent process of the sidecar when it started: the native app. */
  parent: number;
  /** How often the watchdog reads the parent process, in milliseconds. */
  checkInterval: number;
  /** How long the watchdog waits after the parent is gone, in milliseconds. */
  exitDelay: number;
}

/**
 * Sends SIGKILL to the process group of the sidecar: the sidecar, the
 * Kubernetes proxies and the port forwards. The native app starts the sidecar
 * as the leader of a group of its own. When it is not one, there is no group
 * with its process ID, and the sidecar kills only itself.
 */
export const killSidecarGroup = () => {
  try {
    process.kill(-process.pid, "SIGKILL");
  } catch {
    process.kill(process.pid, "SIGKILL");
  }
};

/**
 * The code of the watchdog thread. It is a string, so that the bundler leaves
 * it as it is and the thread needs no file of its own. It does what
 * `killSidecarGroup` does.
 */
export const sidecarWatchdogSource = `"use strict";
const { workerData } = require("node:worker_threads");
const { parent, checkInterval, exitDelay } = workerData;

const killGroup = () => {
  try {
    process.kill(-process.pid, "SIGKILL");
  } catch {
    process.kill(process.pid, "SIGKILL");
  }
};

const countDown = () => setTimeout(killGroup, exitDelay);

if (parent === 1 || process.ppid !== parent) {
  countDown();
} else {
  const timer = setInterval(() => {
    if (process.ppid !== parent) {
      clearInterval(timer);
      countDown();
    }
  }, checkInterval);
}
`;

/**
 * Starts a thread that ends the process group of the sidecar `exitDelay`
 * after the parent process is gone. It runs outside the main loop, so it
 * works when the main loop is blocked. It does not keep the sidecar running.
 */
export const startSidecarWatchdog = (options: SidecarWatchdogOptions) => {
  const worker = new Worker(sidecarWatchdogSource, { eval: true, workerData: options });

  worker.unref();

  return worker;
};
