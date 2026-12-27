/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import type { AdditionalPrinterColumnsV1, KubeJsonApiData } from "@freelensapp/kube-object";

// The messages between a frame context of the extension host and the native
// macOS app. Each one is a JSON object with a `type`. The Swift side decodes
// the fixtures in `macos/contract/extension-host`, which a test writes from
// the fixture extension. `freelens/src/extension-host/README.md` describes how
// the app uses them.

export interface Point {
  x: number;
  y: number;
}

/** In CSS pixels, from the top left corner of the web view. */
export interface Rect extends Point {
  width: number;
  height: number;
}

/**
 * What a component or a callback of a registration is about. The frame looks
 * the parts up and passes them as the props of C6.
 */
export interface Subject {
  /** A Kubernetes object, as the cluster answers it. */
  object?: KubeJsonApiData;
  /** Whether a `MenuItem` shows in a toolbar. */
  toolbar?: boolean;
  /** The id of a catalog entity. */
  entityId?: string;
  /** A category of the catalog. */
  category?: { group: string; kind: string };
  /** The raw value of a printer column of `object`, and its definition. */
  value?: unknown;
  column?: AdditionalPrinterColumnsV1;
}

export interface SlotGroupLayout {
  id: string;
  /** The visible part of the group in the web view. */
  clip: Rect;
  /** How far the content of the group is scrolled. */
  offset: Point;
}

export interface SlotLayout extends Point {
  slot: string;
  /** In the coordinates of the content of the group. `null`: the size of the content. */
  width: number | null;
  height: number | null;
}

export type RouteAction = "push" | "replace" | "pop";

export type NativeToFrameMessage =
  /** Renders a component of a registration into a slot of a group. */
  | { type: "mount"; slot: string; group: string; registration: string; component: string; subject: Subject }
  /** Changes what the component of a slot is about. The component stays mounted. */
  | { type: "update"; slot: string; subject: Subject }
  | { type: "unmount"; slot: string }
  /** The place of every group and slot. It replaces the layout before it. */
  | { type: "layout"; groups: SlotGroupLayout[]; slots: SlotLayout[]; occluders: Rect[] }
  /** Moves the content of one group, for a scroll. */
  | { type: "scroll"; group: string; offset: Point }
  /** Calls a callback of a registration. The frame answers with `result`. */
  | { type: "call"; id: string; registration: string; callback: string; subject: Subject }
  /** The route of the app changed. `state` is what the `navigate` of the entry had. */
  | { type: "route"; action: RouteAction; url: string; state: string | null }
  /** The user pressed the pointer on native UI. */
  | { type: "pointer-down" }
  /** A native menu of an object opened. The frame answers with `menu-items`, more than once. */
  | { type: "open-menu"; menu: string; object: KubeJsonApiData }
  /** Calls the handler of an item, and closes the menu. */
  | { type: "click-menu-item"; menu: string; source: string; item: string }
  /** The menu closed without a click. */
  | { type: "close-menu"; menu: string };

export interface NativeMenuItem {
  id: string;
  title: string;
  disabled: boolean;
  /** The name of a Material icon, or the text of an SVG. */
  icon: { material: string } | { svg: string } | null;
}

interface PageData {
  /** The path of its route, such as `/extension/<name>/<page>`. */
  path: string;
  enabled: boolean;
}

/** The registrations of one field of C6, as data. */
export type RegistrationData =
  | { field: "globalPages"; data: PageData }
  | { field: "clusterPages"; data: PageData }
  | {
      field: "clusterPageMenus";
      data: {
        /** The ids of the sidebar items of the host for this item and its parent. */
        id: string;
        parentId: string | null;
        /** The path of the page that the item opens. */
        path: string;
        /** The title, when it is a text. The component `Title` always renders it. */
        title: string | null;
        orderNumber: number;
        orderKey: string | null;
        orderNumberInBlock: number | null;
        visible: boolean;
      };
    }
  | { field: "clusterFrameComponents"; data: { id: string; visible: boolean } }
  | { field: "appPreferences"; data: { id: string | null; title: string; tab: string | null } }
  | { field: "appPreferenceTabs"; data: { id: string; title: string; orderNumber: number; visible: boolean } }
  | {
      field: "entitySettings";
      data: {
        id: string;
        title: string;
        group: string;
        kind: string;
        apiVersions: string[];
        source: string | null;
        orderNumber: number;
      };
    }
  | { field: "statusBarItems"; data: { position: "left" | "right"; visible: boolean } }
  | { field: "topBarItems"; data: Record<string, never> }
  | {
      field: "kubeObjectDetailItems";
      data: { kind: string; apiVersions: string[]; orderNumber: number; visible: boolean };
    }
  | { field: "kubeObjectMenuItems"; data: { kind: string; apiVersions: string[]; visible: boolean } }
  | { field: "kubeObjectHandlers"; data: { kind: string; apiVersions: string[] } }
  | { field: "kubeWorkloadsOverviewItems"; data: { orderNumber: number; visible: boolean } }
  | {
      field: "commands";
      /** `title` and `isActive` are those for the active entity. Without one, a command is not active. */
      data: { id: string; title: string; scope: "global" | "entity" | null; isActive: boolean };
    }
  | { field: "welcomeMenus"; data: { title: string; icon: string } }
  | { field: "catalogEntityDetailItems"; data: { kind: string; apiVersions: string[]; orderNumber: number } }
  | {
      field: "additionalCategoryColumns";
      data: {
        id: string;
        group: string;
        kind: string;
        title: string;
        priority: number;
        sortable: boolean;
        searchable: boolean;
        /** The sort key and the search texts of every entity of the category. */
        cells: { entityId: string; sort: (string | number)[]; search: string[] }[];
      };
    }
  | { field: "customCategoryViews"; data: { group: string; kind: string; priority: number; before: boolean } }
  | { field: "customResources"; data: { resources: { group: string; plural: string }[]; enabled: boolean } }
  | {
      field: "customResourceColumns";
      data: { kind: string; apiVersions: string[]; columns: Record<string, "hidden" | "rendered">; enabled: boolean };
    };

export type RegistrationField = RegistrationData["field"];

/**
 * One registration of an extension. `components` are the names for `mount`,
 * and `callbacks` those for `call`.
 */
export type RegistrationSnapshot = {
  id: string;
  extension: { id: string; name: string; sanitizedId: string };
  components: string[];
  callbacks: string[];
} & RegistrationData;

export type FrameToNativeMessage =
  /** The host runs. The registrations of the extensions follow as they load. */
  | { type: "ready" }
  /** The host cannot run in this web view. */
  | { type: "failed"; error: string }
  /** Every registration of the frame. It replaces the list before it. */
  | { type: "registrations"; registrations: RegistrationSnapshot[] }
  /** The size of a slot whose layout has no width or no height. */
  | { type: "slot-size"; slot: string; width: number; height: number }
  /** Where the frame paints outside its slots: menus, tooltips, dialogs and notifications. */
  | { type: "overlays"; rects: Rect[] }
  | { type: "navigate"; action: "push" | "replace"; url: string; state: string | null }
  | { type: "go"; delta: number }
  | { type: "open-external"; url: string }
  | { type: "result"; id: string; error: string | null }
  /** The items of one source of an open menu. They replace the items of the source before them. */
  | { type: "menu-items"; menu: string; source: string; items: NativeMenuItem[] };
