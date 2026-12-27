/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import { beforeEach, describe, expect, it, vi } from "vitest";
import { getDiForUnitTesting } from "../../getDiForUnitTesting";
import isHeadlessSidecarInjectable from "../../start-main-application/headless-sidecar/is-headless-sidecar.injectable";
import electronDialogInjectable from "./electron-dialog.injectable";
import focusApplicationInjectable from "./focus-application.injectable";

import type { DiContainer } from "@ogre-tools/injectable";

const { dialog, calls } = vi.hoisted(() => {
  const calls: string[] = [];
  const record = (name: string, result: unknown) =>
    vi.fn((..._args: unknown[]) => {
      calls.push(name);

      return result;
    });

  return {
    calls,
    dialog: {
      showOpenDialog: record("showOpenDialog", Promise.resolve({ canceled: true, filePaths: [] })),
      showOpenDialogSync: record("showOpenDialogSync", undefined),
      showSaveDialog: record("showSaveDialog", Promise.resolve({ canceled: true, filePath: "" })),
      showSaveDialogSync: record("showSaveDialogSync", ""),
      showErrorBox: record("showErrorBox", undefined),
    },
  };
});

vi.mock("electron", () => ({ dialog }));

const fileDialogs = ["showOpenDialog", "showOpenDialogSync", "showSaveDialog", "showSaveDialogSync"] as const;

describe.each([
  { headless: true, title: "in the headless sidecar", focusFirst: true },
  { headless: false, title: "in the Electron app", focusFirst: false },
])("the file dialogs $title", ({ headless, focusFirst }) => {
  let di: DiContainer;

  beforeEach(() => {
    calls.length = 0;
    di = getDiForUnitTesting();
    di.override(isHeadlessSidecarInjectable, () => headless);
    di.override(focusApplicationInjectable, () => () => calls.push("focus"));
  });

  it.each(fileDialogs)(focusFirst ? "take the focus before %s" : "do not take the focus for %s", (name) => {
    // A new instance per test, against the electron module mocked above.
    const electronDialog = electronDialogInjectable.instantiate(di);
    const options = { title: "Export a theme" };

    // The four file dialogs take the same options argument; the union of their overloads does not.
    (electronDialog[name] as (options: object) => unknown)(options);

    expect(calls).toEqual(focusFirst ? ["focus", name] : [name]);
    expect(dialog[name]).toHaveBeenLastCalledWith(options);
  });

  it("show an error box without taking the focus", () => {
    electronDialogInjectable.instantiate(di).showErrorBox("Heading", "Message");

    expect(calls).toEqual(["showErrorBox"]);
  });

  it(headless ? "wrap the dialog module" : "are the dialog module of Electron", () => {
    expect(electronDialogInjectable.instantiate(di) === (dialog as never)).toBe(!headless);
  });
});
