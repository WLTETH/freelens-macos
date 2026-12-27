/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import { getInjectable } from "@ogre-tools/injectable";
import shellSessionProcessesInjectable from "../shell-session/processes.injectable";

/**
 * Sends SIGHUP to every shell of the terminal, as closing its terminal does.
 * node-pty starts each shell in a session of its own (setsid), so the shells
 * are not in the process group of the sidecar, and the native app cannot stop
 * them with the group. The signal goes to the process group of the shell
 * first, which reaches what runs in it, and to the shell alone when that
 * fails. It is synchronous, so that it can run just before an exit.
 */
const stopShellSessionsInjectable = getInjectable({
  id: "stop-shell-sessions",

  instantiate: (di) => {
    const shellSessionProcesses = di.inject(shellSessionProcessesInjectable);

    return () => {
      for (const { pid } of shellSessionProcesses.values()) {
        // 0 or less would signal the group of the sidecar itself.
        if (!(pid > 0)) {
          continue;
        }

        try {
          process.kill(-pid, "SIGHUP");
        } catch {
          try {
            process.kill(pid, "SIGHUP");
          } catch {
            // The shell is gone.
          }
        }
      }
    };
  },
});

export default stopShellSessionsInjectable;
