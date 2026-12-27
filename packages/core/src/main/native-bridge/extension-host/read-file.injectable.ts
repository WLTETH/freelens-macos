/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import { getInjectable } from "@ogre-tools/injectable";
import { type ExtensionHostFile, toHostFileSegments } from "../../../common/extension-host/protocol";
import { toBase64 } from "../../../common/extension-host/structured-clone-json";
import getBasenameOfPathInjectable from "../../../common/path/get-basename.injectable";
import joinPathsInjectable from "../../../common/path/join-paths.injectable";
import staticFilesDirectoryInjectable from "../../../common/vars/static-files-directory.injectable";
import { sanitizeExtensionName } from "../../../extensions/lens-extension";
import enabledExtensionsInjectable from "../../../features/extensions/enabled/common/enabled-extensions.injectable";
import { contentTypeForFile, parseExtensionFileUrl } from "../../../features/extensions/loader/common/scheme";
import serveExtensionFileInjectable from "../../../features/extensions/loader/main/serve-extension-file.injectable";
import readFileBufferInjectable from "../../fs/read-file-buffer.injectable";
import realPathInjectable from "../../fs/realpath.injectable";
import isLogicalChildPathInjectable from "../../path/is-logical-child-path.injectable";

/** The most bytes in one answer: a frame of the control channel has 16 MiB. */
export const maxRangeLength = 4 * 1024 * 1024;

export type ReadExtensionHostFile = (url: string, offset: number) => Promise<ExtensionHostFile>;

/**
 * Reads a file for the scheme handlers of the native app, which serve the web
 * views of the extension host:
 *
 * - `freelens-app://<frame>/<path>` is a file of the bundle of the host. A
 *   path without a file extension is a route of the frame, so it answers the
 *   document, as the static file route of the Electron app does;
 * - `freelens-extension://…` is a file of an extension, as in the Electron
 *   app, but only of an enabled one.
 *
 * Nothing outside those folders is read, symbolic links included.
 */
const readExtensionHostFileInjectable = getInjectable({
  id: "read-extension-host-file",

  instantiate: (di): ReadExtensionHostFile => {
    const readFileBuffer = di.inject(readFileBufferInjectable);
    const realPath = di.inject(realPathInjectable);
    const joinPaths = di.inject(joinPathsInjectable);
    const getBasenameOfPath = di.inject(getBasenameOfPathInjectable);
    const isLogicalChildPath = di.inject(isLogicalChildPathInjectable);
    const serveExtensionFile = di.inject(serveExtensionFileInjectable);
    const enabledExtensions = di.inject(enabledExtensionsInjectable);
    const bundleDirectory = joinPaths(di.inject(staticFilesDirectoryInjectable), "build", "extension-host");

    const readBundleFile = async (segments: string[]): Promise<Response> => {
      const isRoute = !segments.at(-1)?.includes(".");

      try {
        const root = await realPath(bundleDirectory);
        const file = await realPath(joinPaths(root, ...(isRoute ? ["index.html"] : segments)));

        if (!isLogicalChildPath(root, file)) {
          return new Response(null, { status: 403 });
        }

        return new Response(new Uint8Array(await readFileBuffer(file)), {
          headers: { "content-type": contentTypeForFile(getBasenameOfPath(file)) },
        });
      } catch {
        return new Response(null, { status: 404 });
      }
    };

    const readExtensionFile = async (url: string): Promise<Response> => {
      const name = parseExtensionFileUrl(url)?.sanitizedName;

      if (!name) {
        return new Response(null, { status: 400 });
      }

      if (!enabledExtensions.get().some((enabled) => sanitizeExtensionName(enabled) === name)) {
        return new Response(null, { status: 403 });
      }

      return serveExtensionFile(new Request(url));
    };

    return async (url, offset) => {
      const segments = toHostFileSegments(url);
      const response = await (segments ? readBundleFile(segments) : readExtensionFile(url));
      const bytes = new Uint8Array(await response.arrayBuffer());

      return {
        status: response.status,
        contentType: response.headers.get("content-type") ?? undefined,
        size: bytes.length,
        data: toBase64(bytes.subarray(offset, offset + maxRangeLength)),
      };
    };
  },
});

export default readExtensionHostFileInjectable;
