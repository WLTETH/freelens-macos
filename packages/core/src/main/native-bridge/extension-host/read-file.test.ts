/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import { mkdirSync, mkdtempSync, realpathSync, rmSync, symlinkSync, writeFileSync } from "node:fs";
import { readFile, realpath } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { runInAction } from "mobx";
import { afterEach, beforeEach, describe, expect, it } from "vitest";
import directoryForUserDataInjectable from "../../../common/app-paths/directory-for-user-data/directory-for-user-data.injectable";
import staticFilesDirectoryInjectable from "../../../common/vars/static-files-directory.injectable";
import enabledExtensionsStateInjectable from "../../../features/extensions/enabled/common/state.injectable";
import installedExtensionsStateInjectable from "../../../features/extensions/installer/common/installed-extensions-state.injectable";
import readFileBufferInjectable from "../../fs/read-file-buffer.injectable";
import realPathInjectable from "../../fs/realpath.injectable";
import { getDiForUnitTesting } from "../../getDiForUnitTesting";
import readExtensionHostFileInjectable, { maxRangeLength, type ReadExtensionHostFile } from "./read-file.injectable";

import type { LensExtensionState } from "../../../features/extensions/enabled/common/state.injectable";

const extensionUrl = "freelens-extension://extensions/some--extension/1.0.0-0f1e2d3c";

describe("the files of the extension host", () => {
  let directory: string;
  let read: ReadExtensionHostFile;
  let enabled: Map<string, LensExtensionState>;

  const text = async (url: string) => {
    const { status, data } = await read(url, 0);

    return status === 200 ? atob(data) : status;
  };

  beforeEach(() => {
    directory = realpathSync(mkdtempSync(join(tmpdir(), "extension-host-")));

    const bundle = join(directory, "static/build/extension-host");
    const extension = join(directory, "extensions/some--extension/1.0.0-0f1e2d3c");

    mkdirSync(join(bundle, "assets"), { recursive: true });
    mkdirSync(extension, { recursive: true });
    writeFileSync(join(directory, "secret.txt"), "secret");
    writeFileSync(join(directory, "static/build/main.js"), "main");
    writeFileSync(join(bundle, "index.html"), "document");
    writeFileSync(join(bundle, "assets/index.js"), "script");
    symlinkSync(join(directory, "secret.txt"), join(bundle, "link.txt"));
    writeFileSync(join(extension, "renderer.js"), "extension");
    symlinkSync(join(directory, "secret.txt"), join(extension, "link.txt"));

    const di = getDiForUnitTesting();

    di.override(directoryForUserDataInjectable, () => directory);
    di.override(staticFilesDirectoryInjectable, () => join(directory, "static"));
    di.override(readFileBufferInjectable, () => (path) => readFile(path));
    di.override(realPathInjectable, () => (path) => realpath(path));

    enabled = di.inject(enabledExtensionsStateInjectable);
    runInAction(() => {
      enabled.set("some-id", { name: "@some/extension", enabled: true });
      di.inject(installedExtensionsStateInjectable).set("@some/extension", {
        name: "@some/extension",
        path: extension,
        version: "1.0.0",
        digest: "0f1e2d3c",
        verified: true,
      });
    });
    read = di.inject(readExtensionHostFileInjectable);
  });

  afterEach(() => rmSync(directory, { recursive: true, force: true }));

  it("reads a file of the bundle with its type and size", async () => {
    expect(await read("freelens-app://renderer.freelens.app/assets/index.js", 0)).toEqual({
      status: 200,
      contentType: "text/javascript; charset=utf-8",
      size: 6,
      data: btoa("script"),
    });
  });

  it("answers the document for the root and for a route", async () => {
    expect(await text("freelens-app://renderer.freelens.app/")).toBe("document");
    expect(await text("freelens-app://abc.renderer.freelens.app/extension/some--extension/page?a=b.c")).toBe(
      "document",
    );
  });

  it.each([
    ["a file outside the bundle", "freelens-app://renderer.freelens.app/%2e%2e/main.js", 404],
    ["an encoded separator", "freelens-app://renderer.freelens.app/..%2Fmain.js", 400],
    ["a link out of the bundle", "freelens-app://renderer.freelens.app/link.txt", 403],
    ["a missing file", "freelens-app://renderer.freelens.app/assets/other.js", 404],
    ["a link out of an extension", `${extensionUrl}/link.txt`, 403],
    ["another scheme", "file:///etc/hosts", 400],
    ["no url", "x", 400],
  ])("refuses %s", async (_name, url, status) => {
    expect(await text(url)).toBe(status);
  });

  it("reads a file of an extension only while it is enabled", async () => {
    expect(await text(`${extensionUrl}/renderer.js`)).toBe("extension");

    runInAction(() => enabled.set("some-id", { name: "@some/extension", enabled: false }));

    expect(await text(`${extensionUrl}/renderer.js`)).toBe(403);
  });

  it("reads a long file in ranges", async () => {
    const url = "freelens-app://renderer.freelens.app/assets/long.txt";

    writeFileSync(join(directory, "static/build/extension-host/assets/long.txt"), "x".repeat(maxRangeLength + 3));

    const first = await read(url, 0);
    const second = await read(url, maxRangeLength);

    expect(first.size).toBe(maxRangeLength + 3);
    expect(atob(first.data)).toHaveLength(maxRangeLength);
    expect(atob(second.data)).toBe("xxx");
  });
});
