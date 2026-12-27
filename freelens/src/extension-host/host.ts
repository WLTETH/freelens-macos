/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

// The renderer of the Electron app (../renderer/index.ts) without its views:
// the same container and features, on which `registerExtensionHost` puts the
// native app in the place of the views.

import "@freelensapp/core/styles";
import "@freelensapp/button/styles";
import "@freelensapp/error-boundary/styles";
import "@freelensapp/tooltip/styles";
import "@freelensapp/resizing-anchor/styles";
import "@freelensapp/icon/styles";
import "@freelensapp/animate/styles";
import "@freelensapp/notifications/styles";
import "@freelensapp/spinner/styles";

import { animateFeature } from "@freelensapp/animate";
import { applicationFeature, startApplicationInjectionToken } from "@freelensapp/application";
import { clusterSidebarFeature } from "@freelensapp/cluster-sidebar";
import {
  assertSingleInstances,
  type NativeApp,
  registerExtensionHost,
  startExtensionHost,
} from "@freelensapp/core/extension-host";
import {
  assertExtensionApiSingletonNames,
  commonExtensionApi as Common,
  metricsFeature,
  rendererExtensionApi as Renderer,
  registerLensCore,
  rendererExtensionApiSingletonModuleIds,
  rendererExtensionApiSingletons,
} from "@freelensapp/core/renderer";
import { registerFeature } from "@freelensapp/feature-core";
import { keyboardShortcutsFeature } from "@freelensapp/keyboard-shortcuts";
import { kubeApiSpecificsFeature } from "@freelensapp/kube-api-specifics";
import { loggerFeature } from "@freelensapp/logger";
import { messagingFeatureForRenderer } from "@freelensapp/messaging-for-renderer";
import { notificationsFeature } from "@freelensapp/notifications";
import { randomFeature } from "@freelensapp/random";
import { reactApplicationFeature } from "@freelensapp/react-application";
import { routingFeature } from "@freelensapp/routing";
import { createContainer } from "@ogre-tools/injectable";
import { registerMobX } from "@ogre-tools/injectable-extension-for-mobx";
import { runInAction } from "mobx";
import { registerInjectables as registerCommonInjectables } from "../common/register-injectables";
import { registerInjectables as registerRendererInjectables } from "../renderer/register-injectables";

import type { RequestHeader } from "@freelensapp/core/extension-host/protocol";

const environment = "renderer";

export async function startHost(
  nativeApp: NativeApp & { requestHeader: RequestHeader },
  clusterId: string | undefined,
): Promise<void> {
  const di = createContainer(environment);

  di.permitSideEffects();

  runInAction(() => {
    registerMobX(di);
    registerLensCore(di, environment);

    registerFeature(di, loggerFeature);

    registerFeature(
      di,
      applicationFeature,
      messagingFeatureForRenderer,
      keyboardShortcutsFeature,
      reactApplicationFeature,
      routingFeature,
      metricsFeature,
      animateFeature,
      clusterSidebarFeature,
      randomFeature,
      kubeApiSpecificsFeature,
      notificationsFeature,
    );

    registerRendererInjectables(di);
    registerCommonInjectables(di);
  });

  registerExtensionHost(di, {
    nativeApp,
    clusterId,
    origin: location.origin,
    requestHeader: nativeApp.requestHeader,
  });

  assertExtensionApiSingletonNames(rendererExtensionApiSingletons, rendererExtensionApiSingletonModuleIds);
  globalThis.FreelensExtensionApi = { Common, Renderer, ...rendererExtensionApiSingletons };
  assertSingleInstances(globalThis.FreelensExtensionApi);

  await di.inject(startApplicationInjectionToken)();
  startExtensionHost(di);
}
