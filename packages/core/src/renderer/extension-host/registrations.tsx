/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import { type DiContainerForInjection, getInjectable, getInjectionToken } from "@ogre-tools/injectable";
import { computed, type IComputedValue } from "mobx";
import catalogCategoryRegistryInjectable from "../../common/catalog/category-registry.injectable";
import { broadcastMessage } from "../../common/ipc";
import { IpcRendererNavigationEvents } from "../../common/ipc/navigation-events";
import { extensionRegistratorInjectionToken } from "../../extensions/extension-loader/extension-registrator-injection-token";
import { getExtensionId, sanitizeExtensionName } from "../../extensions/lens-extension";
import { getClusterPageMenuOrderInjectable } from "../../features/user-preferences/common/cluster-page-menu-order.injectable";
import catalogEntityRegistryInjectable from "../api/catalog/entity/registry.injectable";
import { getCustomResourcesOfRegistration } from "../components/custom-resource-definitions/custom-resource-registration";
import { checkCustomResourceColumnsRegistration } from "../components/custom-resources/custom-resource-columns-registration";
import extensionShouldBeEnabledForClusterFrameInjectable from "../extension-loader/extension-should-be-enabled-for-cluster-frame.injectable";
import navigateInjectable from "../navigation/navigate.injectable";
import { getExtensionRoutePath } from "../routes/for-extension";
import { routeSpecificComponentInjectionToken } from "../routes/route-specific-component-injection-token";

import type React from "react";

import type { CatalogCategory, CatalogEntity } from "../../common/catalog";
import type { LensRendererExtension } from "../../extensions/lens-renderer-extension";
import type { KubeObjectOnContextMenuOpen } from "../kube-object/handler";
import type { RegistrationData, RegistrationField, RegistrationSnapshot, Subject } from "./native-messages";

/** The props of C6 that a {@link Subject} names. */
export interface SubjectProps {
  object?: any;
  toolbar?: boolean;
  entity?: CatalogEntity;
  category?: CatalogCategory;
  value?: unknown;
  column?: Subject["column"];
}

/**
 * A registration of an extension, for the native app. The app gets the
 * snapshot and names the components and callbacks, which stay here.
 */
export interface NativeRegistration {
  id: string;
  extension: LensRendererExtension;
  components: Record<string, React.ComponentType<any>>;
  callbacks: Record<string, (props: SubjectProps) => unknown>;
  onContextMenuOpen?: KubeObjectOnContextMenuOpen;
  snapshot: IComputedValue<RegistrationSnapshot>;
}

export const nativeRegistrationInjectionToken = getInjectionToken<NativeRegistration>({
  id: "extension-host-native-registration",
});

type DataOf<Field extends RegistrationField> = Extract<RegistrationData, { field: Field }>["data"];

interface Description<Field extends RegistrationField> {
  /** What keeps the registration apart from the others of the field. Its index when left out. */
  key?: string;
  components?: Record<string, React.ComponentType<any> | null | undefined>;
  callbacks?: Record<string, (props: SubjectProps) => unknown>;
  /** Adds items to the menu of an object. */
  onContextMenuOpen?: KubeObjectOnContextMenuOpen;
  /** Runs in a derivation: the app gets a new snapshot when what it reads changes. */
  getData: () => DataOf<Field>;
}

interface Context {
  di: DiContainerForInjection;
  extension: LensRendererExtension;
  /** Whether the extension applies to the cluster of the frame. */
  isEnabledForCluster: () => boolean;
}

type Describe = {
  [Field in RegistrationField]: (
    context: Context,
    registration: LensRendererExtension[Field][number],
  ) => Description<Field> | undefined;
};

// The renderer of a page, which passes it its parameters and shows the tabs of
// its siblings. The route registrator of the host makes it.
const pageOf = ({ di, extension }: Context, pageId: string | undefined) => {
  const path = getExtensionRoutePath(extension, pageId);

  return {
    path,
    Page: () => {
      const { Component } = di
        .injectMany(routeSpecificComponentInjectionToken)
        .find(({ route }) => route.path === path) ?? { Component: null };

      return Component && <Component />;
    },
  };
};

const listOf = <T,>(value: T | T[] | undefined) => (value === undefined ? [] : Array.isArray(value) ? value : [value]);

// The order numbers, the defaults and the conditions are those of the
// registrators of the host, which place the same registrations in its views.
const describe: Describe = {
  globalPages: (context, registration) => {
    const { path, Page } = pageOf(context, registration.id);

    return {
      key: registration.id,
      components: { Page },
      getData: () => ({ path, enabled: registration.enabled?.get() ?? true }),
    };
  },

  clusterPages: (context, registration) => {
    const { path, Page } = pageOf(context, registration.id);

    return {
      key: registration.id,
      components: { Page },
      getData: () => ({ path, enabled: context.isEnabledForCluster() && (registration.enabled?.get() ?? true) }),
    };
  },

  clusterPageMenus: ({ di, extension, isEnabledForCluster }, registration) => {
    const { id, parentId, title, components, target, visible, orderNumber = 9999 } = registration;
    const itemIdOf = (itemId: string) => getExtensionId(`${extension.sanitizedExtensionId}-${itemId}`);
    const orderKey = parentId ? null : getExtensionId(sanitizeExtensionName(extension.name));
    const order = orderKey ? di.inject(getClusterPageMenuOrderInjectable)(orderKey, 9999) : undefined;

    return {
      key: id,
      components: { Title: () => <>{title}</>, Icon: components.Icon },
      getData: () => ({
        id: id ? itemIdOf(id) : getExtensionId(extension.sanitizedExtensionId),
        parentId: parentId ? itemIdOf(parentId) : null,
        path: getExtensionRoutePath(extension, target?.pageId),
        title: typeof title === "string" ? title : null,
        orderNumber: order?.get() ?? orderNumber,
        orderKey,
        orderNumberInBlock: orderKey ? orderNumber : null,
        visible: isEnabledForCluster() && (visible?.get() ?? true),
      }),
    };
  },

  clusterFrameComponents: (_context, { id, shouldRender }) => ({
    key: id,
    // The frame renders it itself, as the cluster frame does.
    getData: () => ({ id, visible: shouldRender.get() }),
  }),

  appPreferences: (_context, { id, title, showInPreferencesTab, components }) => ({
    components: { Input: components.Input, Hint: components.Hint },
    getData: () => ({ id: id ?? null, title, tab: showInPreferencesTab ?? null }),
  }),

  appPreferenceTabs: (_context, { id, title, orderNumber, visible }) => ({
    key: id,
    getData: () => ({ id, title, orderNumber: orderNumber || 100, visible: visible?.get() ?? true }),
  }),

  entitySettings: (_context, registration) => {
    const { title, id = btoa(title), group = "Extensions", kind, apiVersions, source, priority } = registration;

    return {
      components: { View: registration.components.View },
      getData: () => ({
        id,
        title,
        group,
        kind,
        apiVersions: [...apiVersions],
        source: source ?? null,
        orderNumber: priority ?? 50,
      }),
    };
  },

  statusBarItems: (_context, registration) => {
    const isVisible = () => registration.visible?.get() ?? true;

    if (registration?.item) {
      const { item } = registration;

      return {
        components: { Item: () => <>{typeof item === "function" ? item() : item}</> },
        getData: () => ({ position: "right", visible: isVisible() }),
      };
    }

    // The registrator of the host logs a registration with neither.
    if (!registration?.components) {
      return undefined;
    }

    const { Item, position = "right" } = registration.components;

    return { components: { Item }, getData: () => ({ position, visible: isVisible() }) };
  },

  topBarItems: (_context, registration) =>
    registration?.components?.Item && {
      components: { Item: registration.components.Item },
      getData: () => ({}),
    },

  kubeObjectDetailItems: ({ isEnabledForCluster }, { kind, apiVersions, priority, visible, components }) => ({
    components: { Details: components.Details },
    getData: () => ({
      kind,
      apiVersions: [...apiVersions],
      orderNumber: 300 - (priority || 50),
      visible: isEnabledForCluster() && (visible?.get() ?? true),
    }),
  }),

  kubeObjectMenuItems: ({ isEnabledForCluster }, { kind, apiVersions, visible, components }) => ({
    components: { MenuItem: components.MenuItem },
    getData: () => ({
      kind,
      apiVersions: [...apiVersions],
      visible: isEnabledForCluster() && (visible?.get() ?? true),
    }),
  }),

  kubeObjectHandlers: (_context, { kind, apiVersions, onContextMenuOpen }) => ({
    onContextMenuOpen,
    getData: () => ({ kind, apiVersions: [...apiVersions] }),
  }),

  kubeWorkloadsOverviewItems: ({ isEnabledForCluster }, { components, priority, visible }) => ({
    components: { Details: components.Details },
    getData: () => ({
      orderNumber: 0.5 + (priority ? 100 - priority : 50),
      visible: isEnabledForCluster() && (visible?.get() ?? true),
    }),
  }),

  commands: ({ di }, { id, title, scope, isActive, action }) => ({
    key: id,
    callbacks: {
      action: ({ entity }) => {
        if (!entity) {
          throw new Error("A command needs an entity");
        }

        const navigate = di.inject(navigateInjectable);

        return action({
          entity,
          navigate: (url, { forceRootFrame = false } = {}) =>
            forceRootFrame ? void broadcastMessage(IpcRendererNavigationEvents.NAVIGATE_IN_APP, url) : navigate(url),
        });
      },
    },
    getData: () => {
      const entity = di.inject(catalogEntityRegistryInjectable).activeEntity;
      const isText = typeof title === "string";

      return {
        id,
        title: isText ? title : entity ? title({ entity }) : "",
        scope: scope ?? null,
        isActive: Boolean(entity && (isActive?.({ entity }) ?? true)),
      };
    },
  }),

  welcomeMenus: (_context, { title, icon, click }) => ({
    callbacks: { click: () => click() },
    getData: () => ({ title: typeof title === "function" ? title() : title, icon }),
  }),

  catalogEntityDetailItems: (_context, { kind, apiVersions, priority, components }) => ({
    components: { Details: components.Details },
    getData: () => ({ kind, apiVersions: [...apiVersions], orderNumber: priority ?? 50 }),
  }),

  additionalCategoryColumns: ({ di }, registration) => {
    const { id, group, kind, titleProps, priority = 50, renderCell, sortCallback, searchFilter } = registration;

    return {
      components: { Cell: ({ entity }: SubjectProps) => <>{entity && renderCell(entity)}</> },
      getData: () => {
        const category = di.inject(catalogCategoryRegistryInjectable).getForGroupKind(group, kind);
        const entities =
          category && (sortCallback || searchFilter)
            ? di.inject(catalogEntityRegistryInjectable).getItemsForCategory(category)
            : [];

        return {
          id,
          group,
          kind,
          title: titleProps.title,
          priority,
          sortable: Boolean(sortCallback),
          searchable: Boolean(searchFilter),
          cells: entities.map((entity) => ({
            entityId: entity.getId(),
            sort: listOf(sortCallback?.(entity)),
            search: listOf(searchFilter?.(entity)).map(String),
          })),
        };
      },
    };
  },

  customCategoryViews: (_context, { group, kind, priority = 50, components }) => ({
    components: { View: components.View },
    getData: () => ({ group, kind, priority, before: priority < 50 }),
  }),

  customResources: ({ isEnabledForCluster }, registration) => {
    const resources = getCustomResourcesOfRegistration(registration);

    return { getData: () => ({ resources, enabled: isEnabledForCluster() }) };
  },

  customResourceColumns: ({ isEnabledForCluster }, registration) => {
    checkCustomResourceColumnsRegistration(registration);

    const { kind, apiVersions } = registration;
    const columns = Object.entries(registration.columns);

    return {
      // By the name of the column.
      components: Object.fromEntries(columns.map(([name, { Render }]) => [name, Render])),
      getData: () => ({
        kind,
        apiVersions: [...apiVersions],
        columns: Object.fromEntries(columns.map(([name, { hidden }]) => [name, hidden ? "hidden" : "rendered"])),
        enabled: isEnabledForCluster(),
      }),
    };
  },
};

// The registrators of the host leave out one wrong registration of these
// fields and log it. A wrong registration of another field throws, and costs
// the field.
const fieldsWithCheckedItems = new Set<RegistrationField>(["customResources", "customResourceColumns"]);

const toRegistrationInjectable = <Field extends RegistrationField>(
  id: string,
  extension: LensRendererExtension,
  field: Field,
  { components = {}, callbacks = {}, onContextMenuOpen, getData }: Description<Field>,
) => {
  const present = Object.fromEntries(
    Object.entries(components).filter((entry): entry is [string, React.ComponentType<any>] => Boolean(entry[1])),
  );

  return getInjectable({
    id: `extension-host-registration-${id}`,
    instantiate: (): NativeRegistration => ({
      id,
      extension,
      components: present,
      callbacks,
      onContextMenuOpen,
      snapshot: computed(
        () =>
          ({
            id,
            extension: { id: extension.id, name: extension.name, sanitizedId: extension.sanitizedExtensionId },
            components: Object.keys(present),
            callbacks: Object.keys(callbacks),
            field,
            data: getData(),
          }) as RegistrationSnapshot,
      ),
    }),
    injectionToken: nativeRegistrationInjectionToken,
  });
};

const toRegistrator = <Field extends RegistrationField>(field: Field) =>
  getInjectable({
    id: `extension-host-registrator-for-${field}`,

    instantiate: (di) => (ext) => {
      const extension = ext as LensRendererExtension;
      const shouldBeEnabled = di.inject(extensionShouldBeEnabledForClusterFrameInjectable, extension);
      const context: Context = { di, extension, isEnabledForCluster: () => shouldBeEnabled.value.get() };

      const toInjectables = () => {
        const registrations: unknown = extension[field];
        const ids = new Set<string>();

        return (Array.isArray(registrations) ? registrations : []).flatMap((registration, index) => {
          let description: Description<Field> | undefined;

          try {
            description = describe[field](context, registration);
          } catch (error) {
            if (!fieldsWithCheckedItems.has(field)) {
              throw error;
            }
          }

          if (!description) {
            return [];
          }

          const preferredId = `${extension.sanitizedExtensionId}:${field}:${description.key ?? index}`;
          const id = ids.has(preferredId) ? `${preferredId}:${index}` : preferredId;

          ids.add(id);

          return [toRegistrationInjectable(id, extension, field, description)];
        });
      };

      // The host follows the sidebar items of an extension as they change, and
      // reads the other fields once.
      return field === "clusterPageMenus" ? computed(toInjectables) : toInjectables();
    },

    injectionToken: extensionRegistratorInjectionToken,
  });

/** One registrator per field, so that a wrong field costs that field alone. */
export const nativeRegistratorInjectables = (Object.keys(describe) as RegistrationField[]).map(toRegistrator);
