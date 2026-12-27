/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import { getInjectable } from "@ogre-tools/injectable";
import { action, observable } from "mobx";

import type { NativeToFrameMessage, Rect, SlotGroupLayout, SlotLayout, Subject } from "./native-messages";

export interface MountedSlot {
  slot: string;
  group: string;
  registration: string;
  component: string;
  subject: Subject;
}

/** The slots that the native app mounted, and where they are. */
export const slotsInjectable = getInjectable({
  id: "extension-host-slots",

  instantiate: () => {
    const mounted = observable.map<string, MountedSlot>([], { deep: false });
    const groups = observable.map<string, SlotGroupLayout>([], { deep: false });
    const layouts = observable.map<string, SlotLayout>([], { deep: false });
    const occluders = observable.box<Rect[]>([], { deep: false });

    return {
      mounted,
      groups,
      layouts,
      occluders,

      receive: action((message: NativeToFrameMessage) => {
        switch (message.type) {
          case "mount": {
            const { type, ...slot } = message;

            mounted.set(slot.slot, slot);
            break;
          }
          case "update": {
            const slot = mounted.get(message.slot);

            if (slot) {
              mounted.set(message.slot, { ...slot, subject: message.subject });
            }
            break;
          }
          case "unmount":
            mounted.delete(message.slot);
            break;
          case "layout":
            groups.replace(message.groups.map((group) => [group.id, group]));
            layouts.replace(message.slots.map((slot) => [slot.slot, slot]));
            occluders.set(message.occluders);
            break;
          case "scroll": {
            const group = groups.get(message.group);

            if (group) {
              groups.set(message.group, { ...group, offset: message.offset });
            }
            break;
          }
        }
      }),
    };
  },
});
