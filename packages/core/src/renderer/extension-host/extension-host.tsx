/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import { loggerInjectionToken } from "@freelensapp/logger";
import {
  clusterFrameChildComponentInjectionToken,
  rootFrameChildComponentInjectionToken,
} from "@freelensapp/react-application";
import { historyInjectionToken } from "@freelensapp/routing";
import { type DiContainer, getInjectable } from "@ogre-tools/injectable";
import { compareStructural, computed, reaction, runInAction } from "mobx";
import { fetchImplementationInjectionToken } from "../../common/fetch/fetch-injection-token";
import { apiBaseServerAddressInjectionToken } from "../../common/k8s-api/api-base-configs";
import { clusterApiAddressInjectionToken } from "../../common/k8s-api/cluster-api-address-injection-token";
import catalogEntityDetailsComponentInjectable from "../components/catalog/entity-details/component.injectable";
import clusterManagerRootFrameChildComponentInjectable from "../components/cluster-manager/cluster-manager-root-frame-child-component.injectable";
import kubeObjectDetailsClusterFrameChildComponentInjectable from "../components/kube-object-details/kube-object-details-cluster-frame-child-component.injectable";
import clusterFrameLayoutChildComponentInjectable from "../frames/cluster-frame/cluster-frame-layout-child-component.injectable";
import navigateInjectable from "../navigation/navigate.injectable";
import { HostSurface } from "./host-surface";
import { clusterAddress, fetchWithRequestHeader } from "./kubernetes-path";
import { type NativeApp, nativeAppInjectionToken } from "./native-app-injection-token";
import { openMenusInjectable } from "./native-menu-source";
import { reportOverlays } from "./overlays";
import { registrationSnapshotsInjectable, registrationsInjectable } from "./registration-list";
import { nativeRegistratorInjectables } from "./registrations";
import { createRouteMirror, type RouteMirror } from "./route-mirror";
import { slotsInjectable } from "./slots";
import { resolveSubjectInjectable } from "./subject";

import type { RequestHeader } from "../../common/extension-host/protocol";
import type { NativeToFrameMessage } from "./native-messages";

export interface ExtensionHostOptions {
  nativeApp: NativeApp;
  /** The cluster of the frame, or undefined for the root frame. */
  clusterId: string | undefined;
  /** The origin of the document, such as `freelens-app://renderer.freelens.app`. */
  origin: string;
  requestHeader: RequestHeader;
}

const routeMirrorInjectable = getInjectable({
  id: "extension-host-route-mirror",
  instantiate: (di): RouteMirror => createRouteMirror(di.inject(nativeAppInjectionToken)),
});

const surfaceOf = (id: string) => () => ({ id, shouldRender: computed(() => true), Component: HostSurface });

const rootSurfaceInjectable = getInjectable({
  id: "extension-host-root-surface",
  instantiate: surfaceOf("extension-host-root-surface"),
  injectionToken: rootFrameChildComponentInjectionToken,
});

const clusterSurfaceInjectable = getInjectable({
  id: "extension-host-cluster-surface",
  instantiate: surfaceOf("extension-host-cluster-surface"),
  injectionToken: clusterFrameChildComponentInjectionToken,
});

// The native app has these views itself. The other parts of the frames stay:
// the notifications and the dialogs, which extensions open.
const nativeViews = [
  catalogEntityDetailsComponentInjectable,
  clusterFrameLayoutChildComponentInjectable,
  clusterManagerRootFrameChildComponentInjectable,
  kubeObjectDetailsClusterFrameChildComponentInjectable,
];

/**
 * Makes the container of a renderer frame one of the extension host of the
 * native app: it renders extensions into slots, and leaves the views, the
 * route and the connection to the clusters to the app. Call it before the
 * application starts.
 */
export function registerExtensionHost(
  di: DiContainer,
  { nativeApp, clusterId, origin, requestHeader }: ExtensionHostOptions,
): void {
  runInAction(() => {
    di.register(
      getInjectable({
        id: "extension-host-native-app",
        instantiate: () => nativeApp,
        injectionToken: nativeAppInjectionToken,
      }),
      openMenusInjectable,
      registrationSnapshotsInjectable,
      registrationsInjectable,
      resolveSubjectInjectable,
      rootSurfaceInjectable,
      clusterSurfaceInjectable,
      routeMirrorInjectable,
      slotsInjectable,
      ...nativeRegistratorInjectables,
    );
  });

  for (const view of nativeViews) {
    di.override(view, () => ({ id: view.id, shouldRender: computed(() => false), Component: () => null }));
  }

  di.override(historyInjectionToken, (di) => di.inject(routeMirrorInjectable).history);
  // The host goes back after a navigation to the current route. Back is a step
  // of the native app here, so the navigation does not start instead.
  di.override(navigateInjectable, (di) => {
    const navigate = navigateInjectable.instantiate(di, undefined);
    const history = di.inject(historyInjectionToken);

    return (to) => {
      const { pathname, search, hash } = new URL(history.createHref(to), location.href);
      const isCurrent = pathname === location.pathname && search === location.search && hash === location.hash;

      if (!isCurrent) {
        navigate(to);
      }
    };
  });

  // In the root frame there is no cluster whose routes `apiBase` could reach.
  di.override(apiBaseServerAddressInjectionToken, () => (clusterId ? clusterAddress(origin, clusterId) : origin));
  di.override(clusterApiAddressInjectionToken, () => (id: string) => ({ serverAddress: clusterAddress(origin, id) }));
  di.override(fetchImplementationInjectionToken, () => fetchWithRequestHeader(origin, requestHeader));
}

/** Starts to exchange messages with the native app. Call it when the application has started. */
export function startExtensionHost(di: DiContainer): () => void {
  const nativeApp = di.inject(nativeAppInjectionToken);
  const logger = di.inject(loggerInjectionToken);
  const registrations = di.inject(registrationsInjectable);
  const resolveSubject = di.inject(resolveSubjectInjectable);
  const slots = di.inject(slotsInjectable);
  const openMenus = di.inject(openMenusInjectable);
  const routeMirror = di.inject(routeMirrorInjectable);

  const call = async ({ id, registration, callback, subject }: Extract<NativeToFrameMessage, { type: "call" }>) => {
    let failure: string | null = null;

    try {
      const run = registrations.get().get(registration)?.callbacks[callback];
      const props = resolveSubject(subject);

      if (!run || !props) {
        throw new Error(`There is no "${callback}" of "${registration}" for this subject`);
      }

      await run(props);
    } catch (error) {
      logger.error(`[EXTENSION-HOST]: "${callback}" of "${registration}" failed`, error);
      failure = String(error);
    }

    nativeApp.send({ type: "result", id, error: failure });
  };

  const stopMessages = nativeApp.listen((message) => {
    try {
      switch (message.type) {
        case "route":
          routeMirror.apply(message);
          break;
        case "call":
          void call(message);
          break;
        case "pointer-down":
          pressOutside();
          break;
        case "open-menu":
        case "click-menu-item":
        case "close-menu":
          openMenus.receive(message);
          break;
        default:
          slots.receive(message);
      }
    } catch (error) {
      logger.error(`[EXTENSION-HOST]: a "${message.type}" of the app failed`, error);
    }
  });

  nativeApp.send({ type: "ready" });

  const stopSnapshots = reaction(
    () => di.inject(registrationSnapshotsInjectable).get(),
    (snapshots) => nativeApp.send({ type: "registrations", registrations: snapshots }),
    {
      fireImmediately: true,
      equals: compareStructural,
      // The loader registers a field at a time: one message for all of them.
      scheduler: (run) => queueMicrotask(run),
    },
  );
  const stopOverlays = reportOverlays(nativeApp);

  return () => {
    stopMessages();
    stopSnapshots();
    stopOverlays();
  };
}

// The events of a click on something else in the document, for what closes on
// a click outside it: it listens to one of them, and a menu of the host to
// `click`.
const pressOutside = () => {
  for (const type of ["pointerdown", "pointerup"]) {
    document.body.dispatchEvent(new PointerEvent(type, { bubbles: true }));
  }

  for (const type of ["mousedown", "mouseup", "click"]) {
    document.body.dispatchEvent(new MouseEvent(type, { bubbles: true }));
  }
};
