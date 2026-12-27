/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import { getInjectable } from "@ogre-tools/injectable";

import type { ExtensionHostEnvironment } from "../../../common/extension-host/protocol";

// The variables that renderer code of the host reads. The others can hold
// secrets of the user, and a web page has no use for them.
const variableNames = ["DEBUG", "FLATPAK_SANDBOX_DIR", "PTYSHELL", "SHELL", "SNAP"];

/** What the frame contexts of the extension host read from `process`. */
const extensionHostEnvironmentInjectable = getInjectable({
  id: "extension-host-environment",

  instantiate: (): ExtensionHostEnvironment => ({
    platform: process.platform,
    arch: process.arch,
    resourcesPath: process.resourcesPath,
    cwd: process.cwd(),
    env: Object.fromEntries(
      variableNames.flatMap((name) => {
        const value = process.env[name];

        return value === undefined ? [] : [[name, value]];
      }),
    ),
  }),

  causesSideEffects: true,
});

export default extensionHostEnvironmentInjectable;
