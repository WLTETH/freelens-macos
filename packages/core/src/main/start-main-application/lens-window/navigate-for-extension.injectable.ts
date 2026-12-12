/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Copyright (c) OpenLens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import assert from "node:assert";
import { iter } from "@freelensapp/utilities";
import { getInjectable } from "@ogre-tools/injectable";
import clusterFramesInjectable from "../../../common/cluster-frames.injectable";
import { navigateForExtensionChannel } from "../../../features/extensions/navigate/common/channel";
import isHeadlessSidecarInjectable from "../headless-sidecar/is-headless-sidecar.injectable";
import getCurrentApplicationWindowInjectable from "./application-window/get-current-application-window.injectable";
import showApplicationWindowInjectable from "./show-application-window.injectable";

import type { NavigateForExtensionArgs } from "../../../features/extensions/navigate/common/channel";

export type NavigateForExtension = (
  extId: string,
  pageId?: string,
  params?: Record<string, any>,
  frameId?: number,
) => Promise<void>;

const navigateForExtensionInjectable = getInjectable({
  id: "navigate-for-extension",

  instantiate: (di): NavigateForExtension => {
    const getApplicationWindow = di.inject(getCurrentApplicationWindowInjectable);
    const clusterFrames = di.inject(clusterFramesInjectable);
    const showApplicationWindow = di.inject(showApplicationWindowInjectable);
    const isHeadlessSidecar = di.inject(isHeadlessSidecarInjectable);

    return async (extId: string, pageId?: string, params?: Record<string, any>, frameId?: number) => {
      // The headless sidecar has no window to navigate. The native app
      // handles navigation.
      if (isHeadlessSidecar) {
        return;
      }

      await showApplicationWindow();

      const applicationWindow = getApplicationWindow();

      assert(applicationWindow);

      const frameInfo = iter.find(clusterFrames.values(), (frameInfo) => frameInfo.frameId === frameId);

      applicationWindow.send({
        channel: navigateForExtensionChannel.id,
        frameInfo,
        data: { extId, pageId, params } as NavigateForExtensionArgs,
      });
    };
  },
});

export default navigateForExtensionInjectable;
