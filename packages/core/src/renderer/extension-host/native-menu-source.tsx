/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import { ErrorBoundary } from "@freelensapp/error-boundary";
import { Icon } from "@freelensapp/icon";
import { loggerInjectionToken } from "@freelensapp/logger";
import { getInjectable } from "@ogre-tools/injectable";
import { withInjectables } from "@ogre-tools/injectable-react";
import { action, observable } from "mobx";
import { observer } from "mobx-react";
import React, { useEffect, useRef } from "react";
import { MenuContext, type MenuContextValue, MenuItem } from "../components/menu";
import navigateInjectable from "../navigation/navigate.injectable";
import { type NativeApp, nativeAppInjectionToken } from "./native-app-injection-token";
import { registrationsInjectable } from "./registration-list";
import { resolveSubjectInjectable } from "./subject";

import type { KubeJsonApiData, KubeObject } from "@freelensapp/kube-object";
import type { StrictReactNode } from "@freelensapp/utilities";

import type { IComputedValue, IObservableArray, ObservableMap } from "mobx";

import type { KubeObjectContextMenuItem } from "../kube-object/handler";
import type { NativeMenuItem, NativeToFrameMessage } from "./native-messages";
import type { NativeRegistration } from "./registrations";

// The object menu of the native app is an `NSMenu`, which shows a text and an
// icon. The frame renders the items of the extensions out of sight, reads
// their text and icon, and clicks the element when the user picks the item.

interface OpenMenu {
  menu: string;
  data: KubeJsonApiData;
  object: KubeObject;
  /** What the `onContextMenuOpen` handlers add to. */
  added: IObservableArray<KubeObjectContextMenuItem>;
}

const elementKey = (menu: string, source: string, item: string) => JSON.stringify([menu, source, item]);

export const openMenusInjectable = getInjectable({
  id: "extension-host-open-menus",

  instantiate: (di) => {
    const menus = observable.map<string, OpenMenu>([], { deep: false });
    const elements = new Map<string, HTMLElement>();
    const logger = di.inject(loggerInjectionToken);

    const open = action((menu: string, data: KubeJsonApiData) => {
      const object: KubeObject = di.inject(resolveSubjectInjectable)({ object: data })?.object;
      const added = observable.array<KubeObjectContextMenuItem>();

      menus.set(menu, { menu, data, object, added });

      for (const { id, onContextMenuOpen, snapshot } of di.inject(registrationsInjectable).get().values()) {
        try {
          if (onContextMenuOpen && isFor(snapshot.get().data, data)) {
            onContextMenuOpen({ menuItems: added, navigate: di.inject(navigateInjectable) });
          }
        } catch (error) {
          logger.error(`[EXTENSION-HOST]: "${id}" failed to add its menu items`, error);
        }
      }
    });

    return {
      menus,
      elements,

      receive: (message: NativeToFrameMessage) => {
        switch (message.type) {
          case "open-menu":
            open(message.menu, message.object);
            break;
          case "click-menu-item":
            elements.get(elementKey(message.menu, message.source, message.item))?.click();
            menus.delete(message.menu);
            break;
          case "close-menu":
            menus.delete(message.menu);
            break;
        }
      },
    };
  },
});

const isFor = (registration: object, { kind, apiVersion }: KubeJsonApiData) => {
  const target = registration as { kind: string; apiVersions: string[]; visible?: boolean };

  return target.kind === kind && target.apiVersions.includes(apiVersion) && target.visible !== false;
};

const readIcon = (element: Element): NativeMenuItem["icon"] => {
  const material = element.querySelector(".Icon [data-icon-name]")?.getAttribute("data-icon-name");
  const svg = element.querySelector(".Icon svg")?.outerHTML;

  return material ? { material } : svg ? { svg } : null;
};

const readTitle = (element: Element) => {
  const copy = element.cloneNode(true) as Element;

  copy.querySelectorAll(".Icon").forEach((icon) => icon.remove());

  return (copy.textContent ?? "").replace(/\s+/g, " ").trim();
};

/** The menu items in an element, or else its children that have a text. */
const findItems = (root: Element): HTMLElement[] => {
  const items = [...root.querySelectorAll<HTMLElement>(".MenuItem:not(.spacer)")].filter(
    (item) => !item.parentElement?.closest(".MenuItem"),
  );

  return items.length > 0 ? items : ([...root.children] as HTMLElement[]);
};

interface MenuSourceProps {
  menu: string;
  source: string;
  children: StrictReactNode;
}

interface MenuSourceDependencies {
  nativeApp: NativeApp;
  elements: Map<string, HTMLElement>;
}

// The menu around an item is native, and closes by itself.
const nativeMenu: MenuContextValue = { props: { closeOnClickItem: false } as never, close: () => {} };

const NonInjectedMenuSource = ({
  menu,
  source,
  children,
  nativeApp,
  elements,
}: MenuSourceProps & MenuSourceDependencies) => {
  const root = useRef<HTMLDivElement>(null);

  useEffect(() => {
    const ids = new WeakMap<Element, string>();
    const keys = new Set<string>();
    let count = 0;
    let sent = "[]";

    const read = () => {
      keys.forEach((key) => elements.delete(key));
      keys.clear();

      const items = findItems(root.current!).flatMap((element): NativeMenuItem[] => {
        const title = readTitle(element);

        if (!title) {
          return [];
        }

        const id = ids.get(element) ?? String((count += 1));
        const key = elementKey(menu, source, id);

        ids.set(element, id);
        keys.add(key);
        elements.set(key, element);

        return [{ id, title, icon: readIcon(element), disabled: element.classList.contains("disabled") }];
      });
      const text = JSON.stringify(items);

      if (text !== sent) {
        sent = text;
        nativeApp.send({ type: "menu-items", menu, source, items });
      }
    };

    const observer = new MutationObserver(read);

    observer.observe(root.current!, { subtree: true, childList: true, characterData: true, attributes: true });
    read();

    return () => {
      observer.disconnect();
      keys.forEach((key) => elements.delete(key));
    };
  }, []);

  return (
    <div ref={root} hidden style={{ display: "none" }}>
      <MenuContext value={nativeMenu}>
        <ErrorBoundary>{children}</ErrorBoundary>
      </MenuContext>
    </div>
  );
};

const MenuSource = withInjectables<MenuSourceDependencies, MenuSourceProps>(NonInjectedMenuSource, {
  getProps: (di, props) => ({
    ...props,
    nativeApp: di.inject(nativeAppInjectionToken),
    elements: di.inject(openMenusInjectable).elements,
  }),
});

interface Dependencies {
  menus: ObservableMap<string, OpenMenu>;
  registrations: IComputedValue<Map<string, NativeRegistration>>;
}

const AddedItems = observer(({ added, object }: OpenMenu) => (
  <>
    {added.map((item, index) => (
      <MenuItem key={item.id ?? index} onClick={() => item.onClick(object)}>
        <Icon {...(typeof item.icon === "string" ? { material: item.icon } : item.icon)} />
        <span className="title">{item.title}</span>
      </MenuItem>
    ))}
  </>
));

const NonInjectedNativeMenus = observer(({ menus, registrations }: Dependencies) => (
  <>
    {[...menus.values()].map((open) => (
      <React.Fragment key={open.menu}>
        <MenuSource menu={open.menu} source="kubeObjectHandlers">
          <AddedItems {...open} />
        </MenuSource>
        {[...registrations.get().values()]
          .filter(({ components, snapshot }) => components.MenuItem && isFor(snapshot.get().data, open.data))
          .map(({ id, components: { MenuItem: ExtensionMenuItem } }) => (
            <MenuSource key={id} menu={open.menu} source={id}>
              <ExtensionMenuItem object={open.object} toolbar={false} />
            </MenuSource>
          ))}
      </React.Fragment>
    ))}
  </>
));

/** The items of extensions for the open native menus, out of sight. */
export const NativeMenus = withInjectables<Dependencies>(NonInjectedNativeMenus, {
  getProps: (di) => ({
    menus: di.inject(openMenusInjectable).menus,
    registrations: di.inject(registrationsInjectable),
  }),
});
