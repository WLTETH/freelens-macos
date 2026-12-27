/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import { sortBy } from "es-toolkit";

import type { Composite } from "../../common/utils/composite/get-composite/get-composite";
import type { MenuItemRoot } from "../../features/application-menu/main/application-menu-item-composite.injectable";
import type {
  ApplicationMenuItemTypes,
  ClickableMenuItem,
} from "../../features/application-menu/main/menu-items/application-menu-item-injection-token";
import type { TrayMenuItem } from "../tray/tray-menu-item/tray-menu-item-injection-token";

/**
 * An item of the application menu, as the native app gets it. It carries the
 * same fields as the Electron menu template of
 * `populate-application-menu.injectable.ts`: `role` is an Electron menu role
 * and `shortcut` an Electron accelerator.
 */
export type NativeApplicationMenuItem =
  | { kind: "submenu"; id: string; label: string; role?: string; children: NativeApplicationMenuItem[] }
  | { kind: "action"; id: string; label?: string; shortcut?: string; visible?: false }
  | { kind: "os-action"; label?: string; shortcut?: string; visible?: false; role: string }
  | { kind: "separator" };

/** An item of the tray menu, as the Electron tray gets it, without `click`. */
export interface NativeTrayMenuItem {
  id: string;
  parentId: string | null;
  enabled: boolean;
  label?: string;
  tooltip?: string;
  separator?: boolean;
}

type MenuComposite = Composite<ApplicationMenuItemTypes | MenuItemRoot>;

const childrenOf = (composite: Composite<unknown>) =>
  sortBy(composite.children as Composite<ApplicationMenuItemTypes>[], [(child) => child.value.orderNumber]);

function toNativeItem(composite: Composite<ApplicationMenuItemTypes>): NativeApplicationMenuItem {
  const value = composite.value;

  switch (value.kind) {
    case "top-level-menu":
      return {
        kind: "submenu",
        id: composite.id,
        label: value.label,
        ...(value.role ? { role: value.role } : {}),
        children: childrenOf(composite).map(toNativeItem),
      };
    case "sub-menu":
      return {
        kind: "submenu",
        id: composite.id,
        label: value.label,
        children: childrenOf(composite).map(toNativeItem),
      };
    case "clickable-menu-item":
      return {
        kind: "action",
        id: composite.id,
        ...(value.label ? { label: value.label } : {}),
        ...(value.keyboardShortcut ? { shortcut: value.keyboardShortcut } : {}),
        ...(value.visible === false ? { visible: false as const } : {}),
      };
    case "os-action-menu-item":
      return {
        kind: "os-action",
        ...(value.label ? { label: value.label } : {}),
        ...(value.keyboardShortcut ? { shortcut: value.keyboardShortcut } : {}),
        ...(value.visible === false ? { visible: false as const } : {}),
        role: value.actionName,
      };
    case "separator":
      return { kind: "separator" };
  }
}

/** The top-level menus of the application menu, in the order of the Electron menu. */
export function toNativeApplicationMenu(root: MenuComposite): NativeApplicationMenuItem[] {
  return root.children
    .filter((child): child is Composite<ApplicationMenuItemTypes> => child.value.kind !== "root")
    .map(toNativeItem);
}

/** The clickable item of the application menu with the id, at any depth. */
export function findClickableMenuItem(root: MenuComposite, id: string): ClickableMenuItem | undefined {
  for (const child of root.children) {
    const value = child.value;

    if (child.id === id && value.kind === "clickable-menu-item") {
      return value;
    }

    const found = findClickableMenuItem(child, id);

    if (found) {
      return found;
    }
  }

  return undefined;
}

export const toNativeTrayMenuItem = (item: TrayMenuItem): NativeTrayMenuItem => ({
  id: item.id,
  parentId: item.parentId,
  enabled: item.enabled.get(),
  ...(item.label ? { label: item.label.get() } : {}),
  ...(item.tooltip ? { tooltip: item.tooltip } : {}),
  ...(item.separator ? { separator: true } : {}),
});

/** The `id` of the payload of a click request, or an error. */
export function menuItemIdOf(payload: unknown): string {
  if (typeof payload === "object" && payload !== null && typeof (payload as { id?: unknown }).id === "string") {
    return (payload as { id: string }).id;
  }

  throw new Error('The payload must be an object with a string "id"');
}
