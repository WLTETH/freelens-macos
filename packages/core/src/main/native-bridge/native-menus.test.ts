/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import { computed } from "mobx";
import { describe, expect, it, vi } from "vitest";
import { findClickableMenuItem, menuItemIdOf, toNativeApplicationMenu, toNativeTrayMenuItem } from "./native-menus";

import type { Composite } from "../../common/utils/composite/get-composite/get-composite";

const node = (value: any, children: Composite<any>[] = []): Composite<any> => ({
  id: value.id,
  parentId: value.parentId,
  value,
  children,
});

const onClick = vi.fn();

const root = node({ id: "root", kind: "root", orderNumber: -Infinity }, [
  node({ id: "file", parentId: "root", kind: "top-level-menu", label: "File", orderNumber: 10 }, [
    node({ id: "quit", parentId: "file", kind: "clickable-menu-item", label: "Quit", orderNumber: 30, onClick }),
    node({ id: "separator-1", parentId: "file", kind: "separator", orderNumber: 20 }),
    node({ id: "recent", parentId: "file", kind: "sub-menu", label: "Recent", orderNumber: 10 }, [
      node({
        id: "hidden-shortcut",
        parentId: "recent",
        kind: "clickable-menu-item",
        label: "Back",
        keyboardShortcut: "CmdOrCtrl+[",
        visible: false,
        orderNumber: 10,
        onClick,
      }),
    ]),
  ]),
  node({ id: "edit", parentId: "root", kind: "top-level-menu", label: "Edit", role: "editMenu", orderNumber: 20 }, [
    node({
      id: "copy",
      parentId: "edit",
      kind: "os-action-menu-item",
      label: "Copy",
      keyboardShortcut: "CmdOrCtrl+C",
      actionName: "copy",
      orderNumber: 10,
    }),
  ]),
]);

describe("the application menu for the native app", () => {
  it("keeps the fields of the Electron menu template, with children in their order", () => {
    expect(toNativeApplicationMenu(root)).toEqual([
      {
        kind: "submenu",
        id: "file",
        label: "File",
        children: [
          {
            kind: "submenu",
            id: "recent",
            label: "Recent",
            children: [
              { kind: "action", id: "hidden-shortcut", label: "Back", shortcut: "CmdOrCtrl+[", visible: false },
            ],
          },
          { kind: "separator" },
          { kind: "action", id: "quit", label: "Quit" },
        ],
      },
      {
        kind: "submenu",
        id: "edit",
        label: "Edit",
        role: "editMenu",
        children: [{ kind: "os-action", label: "Copy", shortcut: "CmdOrCtrl+C", role: "copy" }],
      },
    ]);
  });

  it("is plain JSON", () => {
    const menu = toNativeApplicationMenu(root);

    expect(JSON.parse(JSON.stringify(menu))).toEqual(menu);
  });

  it("finds a clickable item at any depth", () => {
    expect(findClickableMenuItem(root, "hidden-shortcut")?.label).toBe("Back");
    expect(findClickableMenuItem(root, "quit")?.onClick).toBe(onClick);
  });

  it("finds no item for a menu, an OS action or an unknown id", () => {
    expect(findClickableMenuItem(root, "file")).toBeUndefined();
    expect(findClickableMenuItem(root, "copy")).toBeUndefined();
    expect(findClickableMenuItem(root, "nope")).toBeUndefined();
  });
});

describe("the tray menu for the native app", () => {
  it("gives the values of the computed fields, without the click handler", () => {
    expect(
      toNativeTrayMenuItem({
        id: "open-app",
        parentId: null,
        orderNumber: 10,
        enabled: computed(() => true),
        visible: computed(() => true),
        label: computed(() => "Open Freelens"),
        tooltip: "Open the window",
        click: () => {},
      }),
    ).toEqual({ id: "open-app", parentId: null, enabled: true, label: "Open Freelens", tooltip: "Open the window" });
  });

  it("marks a separator", () => {
    expect(
      toNativeTrayMenuItem({
        id: "separator",
        parentId: "parent",
        orderNumber: 20,
        enabled: computed(() => false),
        visible: computed(() => true),
        separator: true,
      }),
    ).toEqual({ id: "separator", parentId: "parent", enabled: false, separator: true });
  });
});

describe("the id of a click request", () => {
  it("is the id of the payload", () => {
    expect(menuItemIdOf({ id: "quit" })).toBe("quit");
  });

  it.each([null, "quit", [], { id: 1 }])("is an error for %j", (payload) => {
    expect(() => menuItemIdOf(payload)).toThrow('The payload must be an object with a string "id"');
  });
});
