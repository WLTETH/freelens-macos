/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Copyright (c) OpenLens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import assert from "node:assert";
import { iter } from "@freelensapp/utilities";
import { getInjectable } from "@ogre-tools/injectable";
import clusterFramesInjectable from "../../../common/cluster-frames.injectable";
import extensionLoaderInjectable from "../../../extensions/extension-loader/extension-loader.injectable";
import { getSanitizedPath, sanitizeExtensionName } from "../../../extensions/lens-extension";
import { navigateForExtensionChannel } from "../../../features/extensions/navigate/common/channel";
import { navigationTapChannelId } from "../../native-bridge/navigate-channel.injectable";
import sentMessageTapInjectable from "../../native-bridge/sent-message-tap.injectable";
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
    const sentMessageTap = di.inject(sentMessageTapInjectable);
    const extensionLoader = di.inject(extensionLoaderInjectable);

    return async (extId: string, pageId?: string, params?: Record<string, any>, frameId?: number) => {
      // The headless sidecar has no window to navigate. The native app has
      // the window, so it gets the path of the page of the extension.
      if (isHeadlessSidecar) {
        const extension = extensionLoader.getInstanceById(extId);

        if (extension) {
          sentMessageTap.emit(navigationTapChannelId, {
            url: getExtensionPageUrl(sanitizeExtensionName(extension.name), pageId, params),
          });
        }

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

/**
 * The path of a page of an extension, as the renderer builds it, with the
 * parameters as text. A parameter of the renderer that has a type of its own
 * is written with `String`, or once per element for an array.
 */
export function getExtensionPageUrl(sanitizedExtensionId: string, pageId?: string, params: Record<string, any> = {}) {
  const path = getSanitizedPath("/extension", pageId ? `${sanitizedExtensionId}/${pageId}` : sanitizedExtensionId);
  const query = new URLSearchParams();

  for (const [key, value] of Object.entries(params)) {
    for (const item of Array.isArray(value) ? value : [value]) {
      if (item !== undefined && item !== null) {
        query.append(key, typeof item === "object" ? JSON.stringify(item) : String(item));
      }
    }
  }

  const text = query.toString();

  return text ? `${path}?${text}` : path;
}
