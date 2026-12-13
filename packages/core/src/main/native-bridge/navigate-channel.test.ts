/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import { describe, expect, it, vi } from "vitest";
import { getDiForUnitTesting } from "../getDiForUnitTesting";
import isHeadlessSidecarInjectable from "../start-main-application/headless-sidecar/is-headless-sidecar.injectable";
import navigateInjectable from "../start-main-application/lens-window/navigate.injectable";
import navigateChannelInjectable from "./navigate-channel.injectable";

describe("navigation in the headless sidecar", () => {
  it("is the navigate subscription channel", () => {
    const di = getDiForUnitTesting();

    expect(di.inject(navigateChannelInjectable).id).toBe("navigate");
  });

  it("sends the url of a navigation to the native app", async () => {
    const di = getDiForUnitTesting();

    di.override(isHeadlessSidecarInjectable, () => true);

    const emit = vi.fn();
    const stop = di.inject(navigateChannelInjectable).subscribe?.(emit);

    await di.inject(navigateInjectable)("/catalog/entity.k8slens.dev/KubernetesCluster");

    expect(emit).toHaveBeenCalledExactlyOnceWith({ url: "/catalog/entity.k8slens.dev/KubernetesCluster" });

    stop?.();
    await di.inject(navigateInjectable)("/preferences");

    expect(emit).toHaveBeenCalledTimes(1);
  });

  it("does not send a navigation of the Electron app", async () => {
    const di = getDiForUnitTesting();

    di.override(isHeadlessSidecarInjectable, () => false);

    const emit = vi.fn();

    di.inject(navigateChannelInjectable).subscribe?.(emit);

    // The Electron app navigates through its window, which unit tests do not have.
    await di
      .inject(navigateInjectable)("/catalog")
      .catch(() => undefined);

    expect(emit).not.toHaveBeenCalled();
  });
});
