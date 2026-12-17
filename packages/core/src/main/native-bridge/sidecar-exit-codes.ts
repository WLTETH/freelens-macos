/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

/**
 * The exit code of the headless sidecar when another Freelens holds the lock
 * of the shared data directory, such as the Electron app. The native app does
 * not start the sidecar again for it, and says that Freelens already runs.
 * `SidecarClientError.alreadyRunningExitCode` of the native app has the same
 * value.
 */
export const sidecarAlreadyRunningExitCode = 75;
