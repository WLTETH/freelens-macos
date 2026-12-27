/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import { loggerInjectionToken } from "@freelensapp/logger";
import { getInjectable } from "@ogre-tools/injectable";
import { computedInjectManyInjectionToken } from "@ogre-tools/injectable-extension-for-mobx";
import { computed } from "mobx";
import { type NativeRegistration, nativeRegistrationInjectionToken } from "./registrations";

import type { RegistrationSnapshot } from "./native-messages";

/** The registrations of the extensions of the frame, by id. */
export const registrationsInjectable = getInjectable({
  id: "extension-host-registrations",

  instantiate: (di) => {
    const registrations = di.inject(computedInjectManyInjectionToken)(nativeRegistrationInjectionToken);

    return computed(() => new Map<string, NativeRegistration>(registrations.get().map((item) => [item.id, item])));
  },
});

/**
 * The snapshots for the native app. A registration whose fields throw is left
 * out and logged, so that it does not cost the others.
 */
export const registrationSnapshotsInjectable = getInjectable({
  id: "extension-host-registration-snapshots",

  instantiate: (di) => {
    const registrations = di.inject(registrationsInjectable);
    const logger = di.inject(loggerInjectionToken);

    return computed(() =>
      [...registrations.get().values()].flatMap(({ id, snapshot }): RegistrationSnapshot[] => {
        try {
          return [snapshot.get()];
        } catch (error) {
          logger.error(`[EXTENSION-HOST]: the registration "${id}" is skipped`, error);

          return [];
        }
      }),
    );
  },
});
