/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import { getInjectable } from "@ogre-tools/injectable";
import { reaction } from "mobx";
import { toJS } from "../../common/utils/toJS";
import catalogEntityRegistryInjectable from "../catalog/entity-registry.injectable";
import { nativeBridgeChannelInjectionToken } from "./native-bridge-channel-injection-token";

/**
 * The catalog entities of main, as `catalog-sync-to-renderer` sends them to
 * the renderer: all of them at once when the subscription starts, and again
 * on each change, at most every 100 ms.
 */
const catalogEntitiesChannelInjectable = getInjectable({
  id: "native-bridge-catalog-entities-channel",

  instantiate: (di) => {
    const catalogEntityRegistry = di.inject(catalogEntityRegistryInjectable);

    return {
      id: "catalog-entities",
      subscribe: (emit: (payload: unknown) => void) =>
        reaction(() => toJS(catalogEntityRegistry.items), emit, { fireImmediately: true, delay: 100 }),
    };
  },

  injectionToken: nativeBridgeChannelInjectionToken,
});

export default catalogEntitiesChannelInjectable;
