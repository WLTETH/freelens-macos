/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import { connection, frameId, ipcRenderer } from "../frame";

// The renderer modules of Electron that the host uses. The other names of
// Electron are undefined, as those of main are in its renderer: the build adds
// them.

export { ipcRenderer };

export const shell = {
  openExternal: async (url: string): Promise<void> => connection.send({ type: "open-external", url }),
};

export const webFrame = { frameToken: frameId };

export default { ipcRenderer, shell, webFrame };
